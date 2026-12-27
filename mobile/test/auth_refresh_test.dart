import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:social_app/data/auth_api.dart';
import 'package:social_app/data/local/session_store.dart';

class _MemorySessionStore implements SessionStore {
  String? access;
  String? refresh;
  bool cleared = false;

  _MemorySessionStore({this.access, this.refresh});

  @override
  Future<String?> readAccessToken() async => access;

  @override
  Future<String?> readRefreshToken() async => refresh;

  @override
  Future<void> writeAccessToken(String token) async => access = token;

  @override
  Future<void> writeRefreshToken(String token) async => refresh = token;

  @override
  Future<void> clearAll() async {
    access = null;
    refresh = null;
    cleared = true;
  }
}

void main() {
  test('expired access token refreshes once and retries original request',
      () async {
    final calls = <String>[];
    final store = _MemorySessionStore(
      access: 'expired-access',
      refresh: 'valid-refresh',
    );
    final client = MockClient((req) async {
      final auth = req.headers['Authorization'] ?? '';
      calls.add('${req.method} ${req.url.path} auth=$auth');
      if (req.url.path == '/v1/me' && auth == 'Bearer expired-access') {
        return http.Response('{"error":"unauthorized"}', 401);
      }
      if (req.url.path == '/v1/auth/refresh') {
        return http.Response(
          jsonEncode({
            'access_token': 'fresh-access',
            'refresh_token': 'fresh-refresh',
          }),
          200,
        );
      }
      if (req.url.path == '/v1/me' && auth == 'Bearer fresh-access') {
        return http.Response('{"username":"alice"}', 200);
      }
      return http.Response('unexpected', 500);
    });

    final api = AuthApi(
      baseUri: Uri.parse('https://api.example.com'),
      client: client,
      sessions: store,
    );

    final resp = await api.authorizedRequest('GET', '/v1/me');
    expect(resp.statusCode, 200);
    expect(store.access, 'fresh-access');
    expect(store.refresh, 'fresh-refresh');
    expect(calls.length, 3);
    expect(calls[1], contains('/v1/auth/refresh'));
  });

  test('failed refresh clears session and throws SessionExpired', () async {
    final store = _MemorySessionStore(
      access: 'expired-access',
      refresh: 'revoked-refresh',
    );
    final client = MockClient((req) async {
      if (req.url.path == '/v1/me') {
        return http.Response('{"error":"unauthorized"}', 401);
      }
      if (req.url.path == '/v1/auth/refresh') {
        return http.Response('{"error":"unauthorized"}', 401);
      }
      return http.Response('unexpected', 500);
    });

    final api = AuthApi(
      baseUri: Uri.parse('https://api.example.com'),
      client: client,
      sessions: store,
    );

    await expectLater(
      api.authorizedRequest('GET', '/v1/me'),
      throwsA(isA<SessionExpired>()),
    );
    expect(store.cleared, isTrue);
    expect(store.access, isNull);
    expect(store.refresh, isNull);
  });
}
