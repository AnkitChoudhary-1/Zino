import 'dart:typed_data';

import 'api_transport.dart';
import 'apis/devices_api.dart';
import 'apis/feed_api.dart';
import 'apis/messages_api.dart';
import 'apis/profile_api.dart';
import 'apis/stories_api.dart';
import 'auth_api.dart';
import 'local/repo_cache.dart';
import 'outbox.dart';
import 'models/message_models.dart';
import 'models/social_models.dart';
import 'repositories/feed_repository.dart';
import 'repositories/profile_repository.dart';

export 'api_transport.dart';
export 'outbox.dart';
export 'apis/devices_api.dart';
export 'apis/feed_api.dart';
export 'apis/messages_api.dart';
export 'apis/profile_api.dart';
export 'apis/stories_api.dart';
export 'models/message_models.dart';
export 'models/social_models.dart';
export 'repositories/feed_repository.dart';
export 'repositories/profile_repository.dart';

/// Thin facade exposing feature APIs and cached repositories behind one
/// shared [ApiTransport].
class SocialApi {
  SocialApi(this.auth, {RepoCache? cache})
      : transport = ApiTransport(auth),
        cache = cache ?? RepoCache.instance {
    feedApi = FeedApi(transport);
    messagesApi = MessagesApi(transport);
    storiesApi = StoriesApi(transport);
    devicesApi = DevicesApi(transport);
    profileApi = ProfileApi(transport);
    feedRepository = FeedRepository(feedApi, cache: this.cache);
    profileRepository =
        ProfileRepository(profileApi, feedApi, cache: this.cache);
  }

  final AuthApi auth;
  final ApiTransport transport;
  final RepoCache cache;
  late final Outbox outbox = Outbox(transport);

  late final FeedApi feedApi;
  late final MessagesApi messagesApi;
  late final StoriesApi storiesApi;
  late final DevicesApi devicesApi;
  late final ProfileApi profileApi;
  late final FeedRepository feedRepository;
  late final ProfileRepository profileRepository;

  // Cached reads (delegated to repositories)
  Future<PostPage> loadFeed(FeedScope scope, {String? cursor}) =>
      feedRepository.load(scope, cursor: cursor);
  Future<List<PostItem>> cachedFeed(FeedScope scope) =>
      feedRepository.cached(scope);
  Future<ProfileSnapshot> loadProfile(String? username) =>
      profileRepository.loadProfile(username);
  Future<ProfileSnapshot?> cachedProfile(String? username) =>
      profileRepository.cachedProfile(username);
  Future<void> clearCache() => cache.clearAll();

  // Image cache (delegated to FeedApi)
  Uint8List? cachedPostImage(String id) => feedApi.cachedPostImage(id);
  Uint8List? cachedPostMedia(String id, int index) =>
      feedApi.cachedPostImage('$id#$index');
  void evictPostImage(String id) => feedApi.evictPostImage(id);
  void clearImageCache() => feedApi.clearImageCache();

  // Profile
  Future<UserProfile> me() => profileApi.me();
  Future<UserSearchPage> suggestUsers() => profileApi.suggestUsers();
  Future<Uint8List> exportAccount() => profileApi.exportAccount();
  Future<void> deleteAccount(String password) async {
    await profileApi.deleteAccount(password);
    clearImageCache();
    try {
      await Future.wait(
          [auth.sessions.clearAll(), clearCache(), outbox.stop(clear: true)]);
    } catch (_) {
      // The server already deleted the account. Never offer a second delete.
      throw const SessionExpired();
    }
  }

  Future<UserProfile> profile(String username) => profileApi.profile(username);
  Future<UserProfile> updateProfile({
    String? username,
    String? displayName,
    String? bio,
    bool? isPrivate,
    bool? showActiveStatus,
    String? birthDate,
    bool? onboarded,
  }) =>
      profileApi.updateProfile(
        username: username,
        displayName: displayName,
        bio: bio,
        isPrivate: isPrivate,
        showActiveStatus: showActiveStatus,
        birthDate: birthDate,
        onboarded: onboarded,
      );
  Future<UserProfile> uploadAvatar({
    required List<int> imageBytes,
    required String filename,
  }) =>
      profileApi.uploadAvatar(imageBytes: imageBytes, filename: filename);
  Future<UserProfile> deleteAvatar() => profileApi.deleteAvatar();
  Future<void> follow(String username) => profileApi.follow(username);
  Future<void> unfollow(String username) => profileApi.unfollow(username);
  Future<UserSearchPage> followRequests({String? cursor}) =>
      profileApi.followRequests(cursor: cursor);
  Future<void> respondFollowRequest(String id, {required bool accept}) =>
      profileApi.respondFollowRequest(id, accept: accept);
  Future<UserSearchPage> followers(String username, {String? cursor}) =>
      profileApi.followers(username, cursor: cursor);
  Future<UserSearchPage> following(String username, {String? cursor}) =>
      profileApi.following(username, cursor: cursor);
  Future<void> block(String username) => profileApi.block(username);
  Future<void> unblock(String username) => profileApi.unblock(username);
  Future<UserSearchPage> searchUsers(String query, {String? cursor}) =>
      profileApi.searchUsers(query, cursor: cursor);
  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
  }) =>
      profileApi.report(
        targetType: targetType,
        targetId: targetId,
        reason: reason,
      );

  // Feed / Posts / Comments / Likes / Bookmarks / Shares
  Future<PostPage> feed({String? cursor}) => feedApi.feed(cursor: cursor);
  Future<PostPage> explore({String? cursor}) => feedApi.explore(cursor: cursor);
  Future<PostPage> exploreByTag(String tag, {String? cursor}) =>
      feedApi.exploreByTag(tag, cursor: cursor);
  Future<PostPage> userPosts(String username, {String? cursor}) =>
      feedApi.userPosts(username, cursor: cursor);
  Future<PostPage> bookmarks({String? cursor}) =>
      feedApi.bookmarks(cursor: cursor);
  Future<PostItem> post(String id) => feedApi.post(id);
  Future<PostItem> createPost({
    required List<int> imageBytes,
    required String filename,
    required String caption,
  }) =>
      feedApi.createPost(
        imageBytes: imageBytes,
        filename: filename,
        caption: caption,
      );
  Future<PostItem?> createPostMultiple({
    required List<({List<int> bytes, String filename})> images,
    required String caption,
    bool commentsDisabled = false,
    bool hideLikeCount = false,
    bool sharingDisabled = false,
    String visibility = 'default',
    String aspectMode = 'original',
    String location = '',
    DateTime? publishedAt,
    List<String>? altTexts,
    void Function(int sent, int total)? onProgress,
  }) =>
      feedApi.createPostMultiple(
        outbox: outbox,
        images: images,
        caption: caption,
        commentsDisabled: commentsDisabled,
        hideLikeCount: hideLikeCount,
        sharingDisabled: sharingDisabled,
        visibility: visibility,
        aspectMode: aspectMode,
        location: location,
        publishedAt: publishedAt,
        altTexts: altTexts,
        onProgress: onProgress,
      );
  Future<PostItem> updatePost(
    String id, {
    String? caption,
    bool? commentsDisabled,
    bool? hideLikeCount,
    bool? sharingDisabled,
    String? visibility,
    String? location,
  }) =>
      feedApi.updatePost(
        id,
        caption: caption,
        commentsDisabled: commentsDisabled,
        hideLikeCount: hideLikeCount,
        sharingDisabled: sharingDisabled,
        visibility: visibility,
        location: location,
      );
  Future<PostItem> updateCaption(String id, String caption) =>
      feedApi.updateCaption(id, caption);
  Future<void> deletePost(String id) => feedApi.deletePost(id);
  Future<Uint8List> postMediaBytes(String id, int index) =>
      feedApi.postMediaBytes(id, index);
  Future<Uint8List> postImage(String id) => feedApi.postImage(id);
  Future<UserSearchPage> postLikes(String id, {String? cursor}) =>
      feedApi.postLikes(id, cursor: cursor);
  Future<void> likePost(String id) => feedApi.likePost(id);
  Future<void> unlikePost(String id) => feedApi.unlikePost(id);
  Future<void> bookmarkPost(String id) => feedApi.bookmarkPost(id);
  Future<void> unbookmarkPost(String id) => feedApi.unbookmarkPost(id);
  Future<ShareResult> sharePost(
    String id, {
    required String channel,
    String? recipientUsername,
  }) =>
      feedApi.sharePost(
        id,
        channel: channel,
        recipientUsername: recipientUsername,
      );
  Future<void> revokeShareLinks(String id) => feedApi.revokeShareLinks(id);
  Future<CommentPage> comments(String postId, {String? cursor}) =>
      feedApi.comments(postId, cursor: cursor);
  Future<CommentItem> addComment(String postId, String body,
          {String? parentId}) =>
      feedApi.addComment(postId, body, parentId: parentId);
  Future<void> deleteComment(String id) => feedApi.deleteComment(id);
  Future<int> likeComment(String commentId) => feedApi.likeComment(commentId);
  Future<int> unlikeComment(String commentId) =>
      feedApi.unlikeComment(commentId);

  // Messages
  Future<ConversationPage> conversations({String? cursor}) =>
      messagesApi.conversations(cursor: cursor);
  Future<int> unreadMessages() => messagesApi.unreadMessages();
  Future<ConversationItem> conversation(String id) =>
      messagesApi.conversation(id);
  Future<ConversationItem> createConversation(String username) =>
      messagesApi.createConversation(username);
  Future<MessagePage> messages(String conversationId, {String? cursor}) =>
      messagesApi.messages(conversationId, cursor: cursor);
  Future<List<MessageItem>> searchMessages(
          String conversationId, String query) =>
      messagesApi.searchMessages(conversationId, query);
  Future<MessageItem> sendMessage(
    String conversationId,
    String body, {
    String? replyToId,
  }) =>
      messagesApi.sendMessage(conversationId, body, replyToId: replyToId);
  Future<MessageItem?> sendMediaMessage(
    String conversationId, {
    required Uint8List imageBytes,
    required String filename,
    String caption = '',
    String? replyToId,
    String? kind,
  }) async {
    if (outbox.enabled) {
      await outbox.enqueue(
          DeliveryKind.media,
          {
            if (caption.isNotEmpty) 'caption': caption,
            if (replyToId != null) 'reply_to_id': replyToId,
            if (kind != null) 'kind': kind,
          },
          conversation: conversationId,
          files: [(bytes: imageBytes, filename: filename)]);
      return null;
    }
    return messagesApi.sendMediaMessage(
      conversationId,
      imageBytes: imageBytes,
      filename: filename,
      caption: caption,
      replyToId: replyToId,
      kind: kind,
    );
  }

  Future<MessageItem> forwardMessage(String messageId, String conversationId) =>
      messagesApi.forwardMessage(messageId, conversationId);
  Future<Uint8List> messageMedia(String messageId) =>
      messagesApi.messageMedia(messageId);
  Future<MessageItem> editMessage(String messageId, String body) =>
      messagesApi.editMessage(messageId, body);
  Future<MessageItem> unsendMessage(String messageId) =>
      messagesApi.unsendMessage(messageId);
  Future<MessageItem> setMessageReaction(String messageId, String emoji) =>
      messagesApi.setMessageReaction(messageId, emoji);
  Future<MessageItem> removeMessageReaction(String messageId) =>
      messagesApi.removeMessageReaction(messageId);
  Future<void> sendTyping(String conversationId) =>
      messagesApi.sendTyping(conversationId);
  Future<void> markConversationRead(String conversationId) =>
      messagesApi.markConversationRead(conversationId);

  // Devices & Notifications
  Future<NotificationPage> notifications({String? cursor}) =>
      devicesApi.notifications(cursor: cursor);
  Future<int> unreadNotifications() => devicesApi.unreadNotifications();
  Future<void> markNotificationsRead({String? id}) =>
      devicesApi.markNotificationsRead(id: id);
  Future<void> registerDevice(String token, {String platform = 'android'}) =>
      devicesApi.registerDevice(token, platform: platform);
  Future<void> unregisterDevice(String token) =>
      devicesApi.unregisterDevice(token);
  Future<Map<String, bool>> notificationPrefs() =>
      devicesApi.notificationPrefs();
  Future<Map<String, bool>> updateNotificationPrefs(Map<String, bool> patch) =>
      devicesApi.updateNotificationPrefs(patch);

  // Stories
  Future<List<StoryGroup>> storyTray() => storiesApi.storyTray();
  Future<List<StoryItem>> userStories(String userId) =>
      storiesApi.userStories(userId);
  Future<StoryItem?> createStory({
    required List<int> bytes,
    required String filename,
    String caption = '',
    void Function(int sent, int total)? onProgress,
  }) async {
    if (outbox.enabled) {
      await outbox.enqueue(DeliveryKind.story, {'caption': caption},
          files: [(bytes: bytes, filename: filename)]);
      return null;
    }
    return storiesApi.createStory(
      bytes: bytes,
      filename: filename,
      caption: caption,
      onProgress: onProgress,
    );
  }

  Future<void> markStoryViewed(String storyId) =>
      storiesApi.markStoryViewed(storyId);
  Future<void> reactToStory(String storyId, String emoji) =>
      storiesApi.reactToStory(storyId, emoji);
  Future<void> removeStoryReaction(String storyId) =>
      storiesApi.removeStoryReaction(storyId);
  Future<List<StoryViewer>> storyViewers(String storyId) =>
      storiesApi.storyViewers(storyId);
  Future<void> deleteStory(String storyId) => storiesApi.deleteStory(storyId);
}
