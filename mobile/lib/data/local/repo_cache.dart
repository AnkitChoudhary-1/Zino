import 'dart:convert';

import '../../core/platform_io.dart';

/// Lightweight in-memory + disk JSON cache scoped per user id.
/// Safe on web (falls back to in-memory only via platform_io stubs).
class RepoCache {
  RepoCache();
  static final RepoCache instance = RepoCache();

  final Map<String, String> _memory = {};
  final Set<String> _knownFiles = {};
  String _activeUserId = '';
  int _generation = 0;

  String get activeUserId => _activeUserId;
  int get generation => _generation;

  void setActiveUser(String userId) {
    if (userId.isEmpty || userId == _activeUserId) {
      return;
    }
    _activeUserId = userId;
  }

  String _scopedKey(String scope, {String? userId}) {
    final uid = (userId ?? _activeUserId).trim();
    final safeUid =
        uid.isEmpty ? 'anon' : uid.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final safeScope = scope.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'zino_cache_${safeUid}_$safeScope.json';
  }

  Future<Map<String, dynamic>?> readJson(String scope, {String? userId}) async {
    final started = _generation;
    final key = _scopedKey(scope, userId: userId);
    final mem = _memory[key];
    if (mem != null) {
      try {
        final decoded = jsonDecode(mem);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
      } catch (_) {}
    }
    try {
      final raw = await readDocFileText(key);
      if (started != _generation || raw == null || raw.isEmpty) {
        return null;
      }
      _memory[key] = raw;
      _knownFiles.add(key);
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {}
    return null;
  }

  Future<void> writeJson(String scope, Map<String, dynamic> value,
      {String? userId}) async {
    final started = _generation;
    final key = _scopedKey(scope, userId: userId);
    final encoded = jsonEncode(value);
    _memory[key] = encoded;
    _knownFiles.add(key);
    try {
      await writeDocFileText(key, encoded);
      if (started != _generation && !_knownFiles.contains(key)) {
        await deleteDocFile(key);
      }
    } catch (_) {}
  }

  Future<void> clearForUser(String userId) async {
    final safeUid = userId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final prefix = 'zino_cache_${safeUid}_';
    final toRemove = <String>{
      ..._memory.keys.where((k) => k.startsWith(prefix)),
      ..._knownFiles.where((k) => k.startsWith(prefix)),
    };
    for (final k in toRemove) {
      _memory.remove(k);
      _knownFiles.remove(k);
      try {
        await deleteDocFile(k);
      } catch (_) {}
    }
  }

  Future<void> clearAll() async {
    _generation++;
    final uid = _activeUserId;
    final toRemove = <String>{..._memory.keys, ..._knownFiles};
    _memory.clear();
    _knownFiles.clear();
    _activeUserId = '';
    // Older app launches may have cached profiles this session never opened.
    try {
      final prefix = 'zino_cache_${uid}_';
      toRemove.addAll((await listCachedDocuments()).where((name) =>
          name.startsWith('zino_cache_anon_') ||
          (uid.isNotEmpty && name.startsWith(prefix))));
    } catch (_) {}
    for (final k in toRemove) {
      try {
        await deleteDocFile(k);
      } catch (_) {}
    }
  }
}
