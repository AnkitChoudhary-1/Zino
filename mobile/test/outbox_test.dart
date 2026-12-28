import 'dart:async';
import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:social_app/data/auth_api.dart';
import 'package:social_app/data/local/session_store.dart';
import 'package:social_app/data/social_api.dart';
import 'package:social_app/features/chat/chat_screen.dart';
import 'package:social_app/features/shared/widgets/outbox_panel.dart';

const thread = '54089d2d-4292-4dc6-8346-7bcc6ab7c620';

class _Tokens extends SessionStore {
  @override
  Future<String?> readAccessToken() async => 'test';
}

class _Storage extends OutboxStore {
  _Storage() : super('test');
  String? data;
  bool full = false;
  final files = <String, List<int>>{};
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String? value) async {
    if (full) throw Exception('no space');
    data = value;
  }

  @override
  Future<void> stage(String id, List<int> bytes) async {
    files[id] = bytes;
  }

  @override
  Stream<List<int>> open(String id) => Stream.value(files[id]!);
  @override
  Future<void> remove(String id) async {
    files.remove(id);
  }
}

Outbox queue(MockClient client) => Outbox(
    ApiTransport(AuthApi(
        baseUri: Uri.https('example.test'),
        sessions: _Tokens(),
        client: client)),
    now: TestWidgetsFlutterBinding.instance.clock.now);

void main() {
  testWidgets(
      'a lost acknowledgement is retried with the same ID before the next reply',
      (t) async {
    final store = _Storage();
    final calls = <http.Request>[];
    final outbox = queue(MockClient((req) async {
      calls.add(req);
      if (calls.length == 1) throw http.ClientException('offline');
      if (calls.length == 2) {
        return http.Response('{"id":"first","replayed":true}', 200);
      }
      return http.Response('{"id":"second"}', 201);
    }));
    await outbox.start(store);
    await outbox.enqueue(DeliveryKind.text, {'body': 'first'},
        conversation: thread);
    await t.pump();
    await outbox.enqueue(
        DeliveryKind.text, {'body': 'second', 'reply_to_id': 'reply'},
        conversation: thread);
    await t.pump();
    expect(outbox.items, hasLength(2));
    expect(calls, hasLength(1));
    await t.pump(const Duration(seconds: 2));
    expect(calls, hasLength(3));
    expect(calls.first.method, 'PUT');
    expect(calls.first.url, calls[1].url);
    expect(calls.first.url.path,
        startsWith('/v1/conversations/$thread/messages/requests/'));
    expect(calls.last.url, isNot(calls.first.url));
    expect(jsonDecode(calls.last.body)['reply_to_id'], 'reply');
    expect(store.data, isNull);
    await outbox.stop();
  });

  testWidgets(
      'media survives restart, streams again, and clears on acknowledgement',
      (t) async {
    final store = _Storage();
    final calls = <http.Request>[];
    final client = MockClient((req) async {
      calls.add(req);
      return calls.length == 1
          ? http.Response('{}', 503)
          : http.Response('{"id":"ok"}', 201);
    });
    final first = queue(client);
    await first.start(store);
    await first.enqueue(DeliveryKind.media, {'kind': 'audio'},
        conversation: thread,
        files: [(bytes: utf8.encode('audio-bytes'), filename: 'clip.m4a')]);
    await t.pump();
    expect(store.files, hasLength(1));
    expect(store.data, isNot(contains('audio-bytes')));
    await first.stop();
    final restored = queue(client);
    await restored.start(store);
    expect(restored.items.single.kind, DeliveryKind.media);
    await t.pump(const Duration(seconds: 3));
    expect(calls, hasLength(2));
    expect(calls.last.url, calls.first.url);
    expect(calls.last.body, contains('name="media"; filename="clip.m4a"'));
    expect(calls.last.body, contains('audio-bytes'));
    expect(store.files, isEmpty);
    expect(restored.items, isEmpty);
    await restored.stop();
  });

  testWidgets('permanent errors wait for a manual retry, other lanes continue',
      (t) async {
    final calls = <Uri>[];
    final outbox = queue(MockClient((r) async {
      calls.add(r.url);
      return calls.length == 1
          ? http.Response('{"error":"invalid_image"}', 400)
          : http.Response('{"id":"done"}', 201);
    }));
    await outbox.start(_Storage());
    await t.pumpWidget(CupertinoApp(home: OutboxPanel(outbox: outbox)));
    await outbox.enqueue(DeliveryKind.story, {}, files: [
      (bytes: [1], filename: 'a.jpg')
    ]);
    await t.pump();
    await outbox.enqueue(DeliveryKind.text, {'body': 'hi'},
        conversation: thread);
    await t.pump(const Duration(minutes: 5));
    expect(calls, hasLength(2));
    expect(find.text('Retry'), findsOneWidget);
    await t.tap(find.text('Retry'));
    await t.pumpAndSettle();
    expect(calls, hasLength(3));
    expect(calls.first, calls.last);
    expect(outbox.items, isEmpty);
    await outbox.stop();
  });

  testWidgets('logout cancels retries and removes queued files', (t) async {
    final store = _Storage();
    var calls = 0;
    final outbox = queue(MockClient((r) async {
      calls++;
      throw TimeoutException('timeout');
    }));
    await outbox.start(store);
    await outbox.enqueue(DeliveryKind.post, {
      'caption': 'test'
    }, files: [
      (bytes: [1], filename: 'a.jpg')
    ]);
    await t.pump();
    await outbox.stop(clear: true);
    await t.pump(const Duration(minutes: 1));
    expect(store.files, isEmpty);
    expect(store.data, isNull);
    expect(calls, 1);
  });

  testWidgets('storage failure retains nothing and never sends', (t) async {
    final store = _Storage()..full = true;
    final outbox = queue(MockClient((r) async => fail('unexpected request')));
    await outbox.start(store);
    await expectLater(
        outbox.enqueue(DeliveryKind.post, {}, files: [
          (bytes: [0], filename: 'a.jpg')
        ]),
        throwsA(isA<SocialException>()));
    expect(outbox.items, isEmpty);
    expect(store.files, isEmpty);
    await outbox.stop();
  });

  testWidgets('chat queues offline and replaces the pending row on reconnect',
      (t) async {
    var online = false;
    final api = SocialApi(AuthApi(
      baseUri: Uri.https('example.test'),
      sessions: _Tokens(),
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
              '{"messages":[],"user":{"username":"bob"}}', 200);
        }
        if (request.method != 'PUT') return http.Response('', 204);
        if (!online) throw http.ClientException('offline');
        return http.Response(
            jsonEncode({
              'id': 'sent',
              'conversation_id': thread,
              'sender_id': 'me',
              'is_mine': true,
              'body': jsonDecode(request.body)['body'],
              'created_at': '2026-12-28T12:00:00Z',
            }),
            201);
      }),
    ));
    final store = _Storage();
    await api.outbox.start(store);
    await t.pumpWidget(CupertinoApp(
        home: ChatScreen(
      api: api,
      conversationId: thread,
      onSessionExpired: () => fail('session expired'),
    )));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('message-input')), 'offline reply');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('send-message')));
    await t.pumpAndSettle();
    expect(find.text('Waiting to retry'), findsOneWidget);
    expect(find.text('Sent'), findsNothing);
    expect(store.data, contains('offline reply'));
    online = true;
    api.outbox.connected();
    await t.pumpAndSettle();
    expect(find.text('offline reply'), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
    expect(store.data, isNull);
    await t.pumpWidget(const SizedBox());
    await api.outbox.stop();
  });

  testWidgets('expired items are removed on restart without sending',
      (t) async {
    final store = _Storage();
    final first = queue(MockClient((r) async => http.Response('{}', 503)));
    await first.start(store);
    await first.enqueue(DeliveryKind.story, {}, files: [
      (bytes: [1], filename: 'a.jpg')
    ]);
    await t.pump();
    await first.stop();
    await t.pump(const Duration(days: 3));
    final restored = queue(MockClient((r) async => fail('expired request')));
    await restored.start(store);
    await t.pump();
    expect(restored.items, isEmpty);
    expect(store.files, isEmpty);
    expect(store.data, isNull);
    await restored.stop();
  });
}
