import 'dart:async';

import '../apis/feed_api.dart';
import '../local/repo_cache.dart';
import '../models/social_models.dart';

enum FeedScope { following, explore }

/// Keep each feed's first page separate for each signed-in account.
class FeedRepository {
  FeedRepository(this.api, {RepoCache? cache})
      : cache = cache ?? RepoCache.instance;

  final FeedApi api;
  final RepoCache cache;
  final _requests = <FeedScope, int>{};

  Future<PostPage> load(FeedScope scope, {String? cursor}) async {
    final user = cache.activeUserId;
    final generation = cache.generation;
    final request = (_requests[scope] ?? 0) + 1;
    if (cursor == null) _requests[scope] = request;
    final page = scope == FeedScope.following
        ? await api.feed(cursor: cursor)
        : await api.explore(cursor: cursor);
    if (cursor == null &&
        generation == cache.generation &&
        request == _requests[scope] &&
        cache.activeUserId.isNotEmpty &&
        (user.isEmpty || user == cache.activeUserId)) {
      unawaited(cache.writeJson('feed_${scope.name}', {
        'posts': page.posts.map((p) => p.toJson()).toList(),
      }));
    }
    return page;
  }

  Future<List<PostItem>> cached(FeedScope scope) async {
    final user = cache.activeUserId;
    if (user.isEmpty) return const [];
    final cached = await cache.readJson('feed_${scope.name}');
    if (user != cache.activeUserId) return const [];
    final raw = cached?['posts'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PostItem.fromJson)
        .toList();
  }
}
