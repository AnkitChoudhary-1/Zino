import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';

import '../core/platform_io.dart';
import 'api_transport.dart';
import 'auth_api.dart';

enum DeliveryKind { text, media, post, story }

typedef Attachment = ({List<int> bytes, String filename});
typedef DeliveryResult = ({
  PendingDelivery item,
  Map<String, dynamic> response
});

class PendingDelivery {
  PendingDelivery(this.id, this.kind, this.fields, this.files,
      this.conversation, this.created,
      {this.failure, this.attempts = 0, this.retryAt});

  final String id;
  final DeliveryKind kind;
  final Map<String, String> fields;
  final List<({String name, int size})> files;
  final String conversation;
  final DateTime created;
  String? failure;
  int attempts;
  DateTime? retryAt;
  double? progress;

  String get lane => conversation.isEmpty ? kind.name : conversation;
  String get endpoint {
    final base = switch (kind) {
      DeliveryKind.text => 'conversations/$conversation/messages',
      DeliveryKind.media => 'conversations/$conversation/media',
      DeliveryKind.post => 'posts',
      DeliveryKind.story => 'stories',
    };
    return '/v1/$base/requests/$id';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'fields': fields,
        'conversation': conversation,
        'files': [
          for (final file in files) {'name': file.name, 'size': file.size}
        ],
        'created': created.toIso8601String(),
        'attempts': attempts,
        'failure': failure,
        'retryAt': retryAt?.toIso8601String(),
      };

  factory PendingDelivery.fromJson(Map<String, dynamic> value) {
    final id = value['id'] as String;
    final conversation = value['conversation'] as String;
    if (!Uuid.isValidUUID(fromString: id) ||
        (conversation.isNotEmpty &&
            !Uuid.isValidUUID(fromString: conversation))) {
      throw const FormatException('Invalid delivery');
    }
    return PendingDelivery(
        id,
        DeliveryKind.values.byName(value['kind']),
        Map<String, String>.from(value['fields']),
        [
          for (final f in value['files'])
            (name: f['name'] as String, size: f['size'] as int)
        ],
        conversation,
        DateTime.parse(value['created']),
        failure: value['failure'],
        attempts: value['attempts'],
        retryAt: DateTime.tryParse(value['retryAt'] ?? ''));
  }
}

/// The secure index holds text, reply IDs and file metadata. Media is streamed
/// from app-private files so retrying a video never requires a second full copy.
class OutboxStore {
  OutboxStore(this.key);
  final String key;
  static const storage = FlutterSecureStorage();
  Future<String?> read() async => kIsWeb ? null : storage.read(key: key);
  Future<void> write(String? data) async {
    // On web the attachment bytes only live for the lifetime of this tab.
    if (kIsWeb) return;
    if (data == null) {
      await storage.delete(key: key);
    } else {
      await storage.write(key: key, value: data);
    }
  }

  Future<void> stage(String id, List<int> bytes) => stageAttachment(id, bytes);
  Stream<List<int>> open(String id) => openAttachment(id);
  Future<void> remove(String id) => removeAttachment(id);
}

class Outbox extends ChangeNotifier {
  Outbox(this.transport, {DateTime Function()? now})
      : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  final ApiTransport transport;
  final _lock = Lock();
  final _items = <PendingDelivery>[];
  final _results = StreamController<DeliveryResult>.broadcast();
  Stream<DeliveryResult> get delivered => _results.stream;
  List<PendingDelivery> get items => List.unmodifiable(_items);
  OutboxStore? _store;
  Timer? _timer;
  bool _closed = false;
  bool _running = false;
  bool get enabled => !_closed && _store != null;
  VoidCallback? onSessionExpired;
  static const _lifetime = Duration(days: 2);

  Future<void> start(OutboxStore store) async {
    if (_closed || enabled) return;
    final data = await store.read();
    if (_closed) return;
    final restored = data == null
        ? <PendingDelivery>[]
        : [
            for (final record in jsonDecode(data) as List)
              PendingDelivery.fromJson(record),
          ];
    _store = store;
    _items.addAll(restored);
    notifyListeners();
    unawaited(flush());
  }

  Future<void> _save() =>
      _store!.write(_items.isEmpty ? null : jsonEncode(_items));

  Future<void> enqueue(DeliveryKind kind, Map<String, String> fields,
      {String conversation = '', List<Attachment> files = const []}) async {
    if (!enabled) throw const SessionExpired();
    final item = PendingDelivery(
        const Uuid().v4(),
        kind,
        Map.of(fields),
        [for (final f in files) (name: f.filename, size: f.bytes.length)],
        conversation,
        _now().toUtc());
    if ((kind == DeliveryKind.text || kind == DeliveryKind.media) &&
        !Uuid.isValidUUID(fromString: conversation)) {
      throw const SocialException('Invalid conversation.');
    }
    if (files.fold<int>(0, (n, f) => n + f.bytes.length) > 500 << 20) {
      throw const SocialException('Choose up to 500 MB of media per upload.');
    }
    try {
      for (var i = 0; i < files.length; i++) {
        await _store!.stage('${item.id}-$i', files[i].bytes);
      }
      await _lock.synchronized(() async {
        if (_closed) throw const SessionExpired();
        if (_items.length >= 50) {
          throw const SocialException(
              'Outbox full. Retry or remove pending items.');
        }
        // Do not let a concurrent flush send an item before durable staging.
        await _store!.write(jsonEncode([..._items, item]));
        _items.add(item);
      });
    } catch (e) {
      await _removeFiles(item);
      if (e is SessionExpired || e is SocialException) rethrow;
      throw const SocialException(
          'Could not save to outbox. Check device storage.');
    }
    if (_closed) return;
    notifyListeners();
    unawaited(flush());
  }

  Future<void> _removeFiles(PendingDelivery item) async {
    for (var i = 0; i < item.files.length; i++) {
      try {
        await _store!.remove('${item.id}-$i');
      } catch (_) {}
    }
  }

  Future<void> _drop(PendingDelivery item) async {
    await _lock.synchronized(() async {
      final index = _items.indexOf(item);
      if (index < 0) return;
      _items.removeAt(index);
      try {
        await _save();
      } catch (_) {
        _items.insert(index, item);
        rethrow;
      }
    });
    await _removeFiles(item);
  }

  Future<void> discard(PendingDelivery item) async {
    if (item.progress != null || _closed) return;
    item.failure = 'Removing…';
    try {
      await _drop(item);
    } catch (_) {
      item.failure = 'Could not remove. Try again.';
    }
    if (!_closed) notifyListeners();
    await flush();
  }

  void retry(PendingDelivery item) {
    if (item.progress != null || _closed) return;
    item.failure = null;
    item.attempts = 0;
    item.retryAt = null;
    notifyListeners();
    unawaited(flush());
  }

  // An established event stream confirms connectivity has returned. Only
  // transient failures are eligible; rejected items still need user action.
  void connected() {
    if (!enabled) return;
    for (final item in _items) {
      if (item.progress == null && item.failure == null) item.retryAt = null;
    }
    unawaited(flush());
  }

  Future<Map<String, dynamic>> _send(PendingDelivery item) async {
    final files = item.files;
    final field = item.kind != DeliveryKind.post
        ? 'media'
        : files.length == 1
            ? 'image'
            : 'images';
    final response = item.kind == DeliveryKind.text
        ? await transport.auth.authorizedRequest('PUT', item.endpoint,
            canSend: () => enabled,
            bodyBytes: utf8.encode(jsonEncode(item.fields)))
        : await transport.auth.authorizedMultipartMany(item.endpoint,
            method: 'PUT',
            fields: item.fields,
            fileField: field,
            files: const [],
            canSend: () => enabled,
            openFiles: () => [
                  for (var i = 0; i < files.length; i++)
                    http.MultipartFile(
                        field, _store!.open('${item.id}-$i'), files[i].size,
                        filename: files[i].name)
                ],
            onProgress: (sent, total) {
              if (_closed || item.progress == null || total <= 0) return;
              final value = sent / total;
              if ((value - item.progress!).abs() < .02 && value < 1) return;
              item.progress = value;
              notifyListeners();
            });
    final result =
        transport.expect(response, response.statusCode == 200 ? 200 : 201);
    if (result['id'] is! String ||
        (response.statusCode == 200 && result['replayed'] != true)) {
      throw const SocialException('Delivery was not confirmed.');
    }
    return result;
  }

  // Only the head of each conversation can advance. An offline or rejected
  // message never causes a later reply in the same thread to overtake it.
  Future<void> flush() async {
    if (!enabled || _running) return;
    _running = true;
    _timer?.cancel();
    try {
      while (enabled) {
        final now = _now().toUtc();
        final seen = <String>{};
        PendingDelivery? next;
        DateTime? wake;
        for (final item in _items) {
          final expiry = item.created.add(_lifetime);
          if (!expiry.isAfter(now)) {
            next = item;
            break;
          }
          if (wake == null || expiry.isBefore(wake)) wake = expiry;
          if (!seen.add(item.lane) || item.failure != null) continue;
          final due = item.retryAt;
          if (due == null || !due.isAfter(now)) {
            next = item;
            break;
          }
          if (due.isBefore(wake)) wake = due;
        }
        if (next == null) {
          if (wake != null) _timer = Timer(wake.difference(now), flush);
          break;
        }
        if (now.difference(next.created) >= _lifetime) {
          await _drop(next);
          if (!_closed) notifyListeners();
          continue;
        }
        next.progress = 0;
        notifyListeners();
        try {
          final result = await _send(next);
          if (_closed) return;
          await _drop(next);
          if (!_closed) _results.add((item: next, response: result));
        } on SessionExpired {
          if (!_closed) onSessionExpired?.call();
          return;
        } catch (e) {
          if (_closed) return;
          final temporary = e is TimeoutException ||
              e is http.ClientException ||
              e is ServiceUnavailable;
          next.attempts++;
          if (temporary) {
            final seconds = next.attempts > 8 ? 300 : 1 << next.attempts;
            next.retryAt = _now().toUtc().add(Duration(seconds: seconds));
          } else {
            next.failure = e is SocialException || e is AuthException
                ? e.toString()
                : 'Delivery unconfirmed';
          }
          await _lock.synchronized(_save);
        } finally {
          next.progress = null;
          if (!_closed) notifyListeners();
        }
      }
    } catch (_) {
      // The last durable snapshot is still safe to replay after storage recovers.
      if (!_closed) _timer = Timer(const Duration(minutes: 1), flush);
    } finally {
      _running = false;
    }
  }

  Future<void> stop({bool clear = false}) async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    await _results.close();
    if ((clear || kIsWeb) && _store != null) {
      await _lock.synchronized(() async {
        for (final item in _items) {
          await _removeFiles(item);
        }
        _items.clear();
        try {
          await _save();
        } catch (_) {
          // Sign-out must finish even if platform storage is unavailable.
        }
      });
    }
  }
}
