import 'dart:async';

import '../apis/feed_api.dart';
import '../local/repo_cache.dart';
import '../models/social_models.dart';

/// Feed reads with first-page caching for instant cold-start restore.
class FeedRepository {
  FeedRepository(this.api, {RepoCache? cache})
      : cache = cache ?? RepoCache.instance;

  static const _exploreScope = 'feed_explore';

  final FeedApi api;
  final RepoCache cache;

  /// Loads the explore feed. The first page (no cursor) is written to the
  /// local cache so the next launch can render it before the network responds.
  Future<PostPage> loadExplore({String? cursor}) async {
    final page = await api.explore(cursor: cursor);
    if (cursor == null) {
      // Memory is updated synchronously; the disk write runs in the background
      // so the UI never waits on storage.
      unawaited(cache.writeJson(_exploreScope, {
        'posts': page.posts.map((p) => p.toJson()).toList(),
      }));
    }
    return page;
  }

  /// Returns the cached explore feed, or an empty list when nothing is stored.
  Future<List<PostItem>> cachedExplore() async {
    final cached = await cache.readJson(_exploreScope);
    final raw = cached?['posts'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PostItem.fromJson)
        .toList();
  }
}
