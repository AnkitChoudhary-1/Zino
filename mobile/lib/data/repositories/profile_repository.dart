import 'dart:async';

import '../apis/feed_api.dart';
import '../apis/profile_api.dart';
import '../local/repo_cache.dart';
import '../models/social_models.dart';

/// A profile and its first page of posts, as shown on the profile screen.
class ProfileSnapshot {
  const ProfileSnapshot({
    required this.profile,
    required this.posts,
    this.nextCursor,
  });

  final UserProfile profile;
  final List<PostItem> posts;
  final String? nextCursor;
}

/// Profile reads with per-user caching for instant cold-start restore.
class ProfileRepository {
  ProfileRepository(this.profileApi, this.feedApi, {RepoCache? cache})
      : cache = cache ?? RepoCache.instance;

  final ProfileApi profileApi;
  final FeedApi feedApi;
  final RepoCache cache;

  String _scope(String? username) =>
      username == null ? 'profile_me' : 'profile_$username';

  /// Loads the signed-in profile (`username == null`) or a public profile,
  /// together with its first page of posts, and caches the result.
  Future<ProfileSnapshot> loadProfile(String? username) async {
    final generation = cache.generation;
    final loaded = username == null
        ? await profileApi.me()
        : await profileApi.profile(username);
    final page = loaded.canViewContent
        ? await feedApi.userPosts(loaded.username)
        : const PostPage(posts: []);
    if (generation == cache.generation) {
      if (loaded.isMe) cache.setActiveUser(loaded.userId);
      if (cache.activeUserId.isNotEmpty) {
        unawaited(cache.writeJson(_scope(username), {
          'profile': loaded.toJson(),
          'posts': page.posts.map((p) => p.toJson()).toList(),
        }));
      }
    }
    return ProfileSnapshot(
      profile: loaded,
      posts: page.posts,
      nextCursor: page.nextCursor,
    );
  }

  /// Returns the cached profile snapshot, or null when nothing is stored.
  Future<ProfileSnapshot?> cachedProfile(String? username) async {
    final user = cache.activeUserId;
    if (user.isEmpty) return null;
    final cached = await cache.readJson(_scope(username));
    if (user != cache.activeUserId) return null;
    final rawProfile = cached?['profile'];
    if (rawProfile is! Map<String, dynamic>) return null;
    final rawPosts = cached?['posts'];
    final posts = rawPosts is List
        ? rawPosts
            .whereType<Map<String, dynamic>>()
            .map(PostItem.fromJson)
            .toList()
        : const <PostItem>[];
    return ProfileSnapshot(
      profile: UserProfile.fromJson(rawProfile),
      posts: posts,
    );
  }
}
