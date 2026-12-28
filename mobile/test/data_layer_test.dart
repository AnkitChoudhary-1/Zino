import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:social_app/data/auth_api.dart';
import 'package:social_app/data/local/repo_cache.dart';
import 'package:social_app/data/local/session_store.dart';
import 'package:social_app/data/social_api.dart';

class _MemoryStore implements SessionStore {
  String? access = 'token';
  String? refresh;

  @override
  Future<String?> readAccessToken() async => access;
  @override
  Future<String?> readRefreshToken() async => refresh;
  @override
  Future<void> writeRefreshToken(String value) async => refresh = value;
  @override
  Future<void> writeAccessToken(String value) async => access = value;
  @override
  Future<void> clearAll() async {
    access = refresh = null;
  }
}

SocialApi _api(MockClient client, {RepoCache? cache}) => SocialApi(
      AuthApi(
        baseUri: Uri.https('example.test'),
        sessions: _MemoryStore(),
        client: client,
      ),
      cache: cache ?? RepoCache(),
    );

String _postJson(String id, String caption) => jsonEncode({
      'id': id,
      'caption': caption,
      'image_url': 'https://media.test/$id.png',
      'created_at': '2026-12-22T10:00:00Z',
      'author': {
        'user_id': 'u1',
        'username': 'alice',
        'display_name': 'Alice',
      },
    });

String _profileJson({
  required String username,
  bool isMe = false,
  bool canViewContent = true,
}) =>
    jsonEncode({
      'user_id': isMe ? 'u1' : 'u2',
      'username': username,
      'display_name': username,
      'is_me': isMe,
      'can_view_content': canViewContent,
    });

void main() {
  test('export preserves the JSON bytes without caching them', () async {
    final bytes = utf8.encode(jsonEncode({
      'profile': {'display_name': 'Zoë'},
      'exported_at': '2026-12-28T12:00:00Z',
      'messages': [
        {'body': 'Hi 👋'}
      ],
    }));
    final api = _api(MockClient((r) async {
      expect(r.method, 'GET');
      expect(r.url.path, '/v1/me/export');
      expect(r.headers['Authorization'], 'Bearer token');
      return http.Response.bytes(bytes, 200,
          headers: {'content-type': 'application/json'});
    }));
    expect(await api.exportAccount(), bytes);
  });

  test(
      'expired token refreshes once; incorrect confirmation keeps the renewed session',
      () async {
    final paths = <String>[];
    final api = _api(MockClient((r) async {
      paths.add(r.url.path);
      if (r.url.path == '/v1/auth/refresh') {
        return http.Response(
            '{"access_token":"new","refresh_token":"rotated"}', 200);
      }
      if (r.headers['Authorization'] == 'Bearer token') {
        return http.Response('{"error":"unauthorized"}', 401);
      }
      return http.Response('{"error":"invalid_credentials"}', 401);
    }));
    await api.auth.sessions.writeRefreshToken('refresh');
    await expectLater(
        api.deleteAccount('wrong'), throwsA(isA<SocialException>()));
    expect(paths, ['/v1/me', '/v1/auth/refresh', '/v1/me']);
    expect(await api.auth.sessions.readRefreshToken(), 'rotated');
  });

  test('feed repository caches the first page and ignores cursor pages',
      () async {
    final requests = <Uri>[];
    final api = _api(MockClient((r) async {
      requests.add(r.url);
      if (r.url.path == '/v1/explore' &&
          r.url.queryParameters['cursor'] == null) {
        return http.Response(
          '{"posts":[${_postJson('p1', 'first')}],"next_cursor":"next"}',
          200,
        );
      }
      if (r.url.path == '/v1/explore' &&
          r.url.queryParameters['cursor'] == 'next') {
        return http.Response(
          '{"posts":[${_postJson('p2', 'second')}]}',
          200,
        );
      }
      return http.Response('{"error":"not_found"}', 404);
    }));

    api.cache.setActiveUser('viewer');
    final first = await api.loadFeed(FeedScope.explore);
    expect(first.posts.single.id, 'p1');
    expect(first.nextCursor, 'next');

    final cached = await api.cachedFeed(FeedScope.explore);
    expect(cached.map((p) => p.id), ['p1']);

    final second = await api.loadFeed(FeedScope.explore, cursor: 'next');
    expect(second.posts.single.id, 'p2');

    // A cursor page must not overwrite the cached first page.
    final stillCached = await api.cachedFeed(FeedScope.explore);
    expect(stillCached.map((p) => p.id), ['p1']);

    await api.clearCache();
    expect(await api.cachedFeed(FeedScope.explore), isEmpty);
    expect(requests.length, 2);
  });

  test('following and explore caches are isolated per account', () async {
    final api = _api(MockClient((r) async {
      final id = r.url.pathSegments.last;
      return http.Response('{"posts":[${_postJson(id, id)}]}', 200);
    }));
    api.cache.setActiveUser('one');
    await api.loadFeed(FeedScope.following);
    await api.loadFeed(FeedScope.explore);
    expect((await api.cachedFeed(FeedScope.following)).single.id, 'feed');
    expect((await api.cachedFeed(FeedScope.explore)).single.id, 'explore');
    api.cache.setActiveUser('two');
    expect(await api.cachedFeed(FeedScope.following), isEmpty);
    expect(await api.cachedFeed(FeedScope.explore), isEmpty);
  });

  test('responses after logout cannot restore the old user or feed', () async {
    final delayed = Completer<void>();
    final api = _api(MockClient((r) async {
      await delayed.future;
      if (r.url.path == '/v1/me') {
        return http.Response(_profileJson(username: 'alice', isMe: true), 200);
      }
      return http.Response('{"posts":[${_postJson('p1', 'private')}]}', 200);
    }));
    api.cache.setActiveUser('u1');
    final profile = api.loadProfile(null);
    final feed = api.loadFeed(FeedScope.following);
    await api.clearCache();
    delayed.complete();
    await profile;
    await feed;
    expect(api.cache.activeUserId, isEmpty);
    api.cache.setActiveUser('u1');
    expect(await api.cachedProfile(null), isNull);
    expect(await api.cachedFeed(FeedScope.following), isEmpty);
  });

  test('profile repository caches profile and posts and tracks active user',
      () async {
    final requests = <String>[];
    final api = _api(MockClient((r) async {
      requests.add(r.url.path);
      if (r.url.path == '/v1/me') {
        return http.Response(_profileJson(username: 'alice', isMe: true), 200);
      }
      if (r.url.path == '/v1/profiles/alice/posts') {
        return http.Response(
          '{"posts":[${_postJson('p1', 'mine')}],"next_cursor":"c2"}',
          200,
        );
      }
      if (r.url.path == '/v1/profiles/bob') {
        return http.Response(
          _profileJson(username: 'bob', canViewContent: false),
          200,
        );
      }
      return http.Response('{"error":"not_found"}', 404);
    }));

    final me = await api.loadProfile(null);
    expect(me.profile.username, 'alice');
    expect(me.posts.single.id, 'p1');
    expect(me.nextCursor, 'c2');
    expect(api.cache.activeUserId, 'u1');

    final cachedMe = await api.cachedProfile(null);
    expect(cachedMe, isNotNull);
    expect(cachedMe!.profile.username, 'alice');
    expect(cachedMe.posts.single.id, 'p1');
    expect(cachedMe.nextCursor, isNull);

    final bob = await api.loadProfile('bob');
    expect(bob.profile.username, 'bob');
    expect(bob.posts, isEmpty);
    expect(requests, isNot(contains('/v1/profiles/bob/posts')));

    final cachedBob = await api.cachedProfile('bob');
    expect(cachedBob!.profile.username, 'bob');
    expect(cachedBob.posts, isEmpty);

    expect(await api.cachedProfile('nobody'), isNull);
  });

  test('RepoCache instances do not share state', () async {
    final a = RepoCache();
    final b = RepoCache();
    await a.writeJson('scope', {'value': 1});
    expect(await a.readJson('scope'), {'value': 1});
    expect(await b.readJson('scope'), isNull);
  });
}
