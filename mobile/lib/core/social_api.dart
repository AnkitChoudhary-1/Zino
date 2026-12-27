import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'auth_api.dart';

class RealtimeEvent {
  final String type;
  final String conversationId;
  final String messageId;
  final String senderId;
  final DateTime timestamp;

  RealtimeEvent({
    required this.type,
    this.conversationId = '',
    this.messageId = '',
    this.senderId = '',
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();
}

class UserProfile {
  final String userId, username, displayName, bio, avatarUrl;
  final int followerCount, followingCount, postCount;
  final bool isFollowing,
      isBlocked,
      isMe,
      isPrivate,
      showActiveStatus,
      isVerified,
      onboarded,
      followRequested,
      canViewContent;
  final String birthDate;
  final DateTime? createdAt;

  const UserProfile({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.bio,
    this.avatarUrl = '',
    required this.followerCount,
    required this.followingCount,
    required this.postCount,
    required this.isFollowing,
    this.isBlocked = false,
    this.isPrivate = false,
    this.showActiveStatus = true,
    this.isVerified = false,
    this.onboarded = true,
    this.birthDate = '',
    this.followRequested = false,
    this.canViewContent = true,
    required this.isMe,
    this.createdAt,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        userId: json['user_id'] as String? ?? '',
        username: json['username'] as String? ?? '',
        displayName: json['display_name'] as String? ?? '',
        bio: json['bio'] as String? ?? '',
        avatarUrl: json['avatar_url'] as String? ?? '',
        followerCount: (json['follower_count'] as num?)?.toInt() ?? 0,
        followingCount: (json['following_count'] as num?)?.toInt() ?? 0,
        postCount: (json['post_count'] as num?)?.toInt() ?? 0,
        isFollowing: json['is_following'] == true,
        isBlocked: json['is_blocked'] == true,
        isPrivate: json['is_private'] == true,
        showActiveStatus: json['show_active_status'] as bool? ?? true,
        isVerified: json['is_verified'] == true,
        onboarded: json['onboarded'] as bool? ?? true,
        birthDate: json['birth_date'] as String? ?? '',
        followRequested: json['follow_requested'] == true,
        canViewContent: json['can_view_content'] as bool? ?? true,
        isMe: json['is_me'] == true,
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      );

  UserProfile copyWith({
    bool? isFollowing,
    bool? isBlocked,
    bool? isPrivate,
    bool? showActiveStatus,
    bool? followRequested,
    bool? canViewContent,
    String? avatarUrl,
    int? followerCount,
    int? followingCount,
  }) =>
      UserProfile(
        userId: userId,
        username: username,
        displayName: displayName,
        bio: bio,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        followerCount: followerCount ?? this.followerCount,
        followingCount: followingCount ?? this.followingCount,
        postCount: postCount,
        isFollowing: isFollowing ?? this.isFollowing,
        isBlocked: isBlocked ?? this.isBlocked,
        isPrivate: isPrivate ?? this.isPrivate,
        showActiveStatus: showActiveStatus ?? this.showActiveStatus,
        followRequested: followRequested ?? this.followRequested,
        canViewContent: canViewContent ?? this.canViewContent,
        isMe: isMe,
        createdAt: createdAt,
      );
}

class PostMediaItem {
  final String url;
  final int width;
  final int height;
  final String contentType;
  final String altText;

  const PostMediaItem({
    required this.url,
    this.width = 0,
    this.height = 0,
    this.contentType = 'image/jpeg',
    this.altText = '',
  });

  bool get isGif => contentType == 'image/gif';
  bool get isVideo => contentType.startsWith('video/');

  factory PostMediaItem.fromJson(Map<String, dynamic> json) => PostMediaItem(
        url: json['url'] as String? ?? '',
        width: (json['width'] as num?)?.toInt() ?? 0,
        height: (json['height'] as num?)?.toInt() ?? 0,
        contentType: json['content_type'] as String? ?? 'image/jpeg',
        altText: json['alt_text'] as String? ?? '',
      );
}

class PostItem {
  final String id, caption, location, imageUrl, visibility, aspectMode;
  final DateTime? publishedAt;
  final int imageWidth, imageHeight;
  final List<PostMediaItem> media;
  final bool commentsDisabled, hideLikeCount, sharingDisabled;
  final String authorUserId, authorUsername, authorDisplayName, authorAvatarUrl;
  final bool authorIsFollowing,
      authorFollowRequested,
      authorIsMe,
      authorIsVerified;
  final DateTime? createdAt;
  final int likeCount, commentCount, shareCount;
  final bool liked, bookmarked;

  const PostItem({
    required this.id,
    required this.caption,
    this.location = '',
    required this.imageUrl,
    this.visibility = 'default',
    this.aspectMode = 'original',
    this.publishedAt,
    this.imageWidth = 0,
    this.imageHeight = 0,
    this.media = const [],
    this.commentsDisabled = false,
    this.hideLikeCount = false,
    this.sharingDisabled = false,
    required this.authorUserId,
    required this.authorUsername,
    required this.authorDisplayName,
    this.authorAvatarUrl = '',
    this.authorIsFollowing = false,
    this.authorFollowRequested = false,
    this.authorIsMe = false,
    this.authorIsVerified = false,
    this.createdAt,
    this.likeCount = 0,
    this.commentCount = 0,
    this.shareCount = 0,
    this.liked = false,
    this.bookmarked = false,
  });

  bool get isScheduled =>
      publishedAt != null && publishedAt!.isAfter(DateTime.now().toUtc());

  /// Aspect ratio override selected by the owner (`original`, `1:1`, `4:5`, `16:9`).
  double? get effectiveAspectRatio {
    switch (aspectMode) {
      case '1:1':
        return 1.0;
      case '4:5':
        return 0.8;
      case '16:9':
        return 16 / 9;
      default:
        return naturalAspectRatio;
    }
  }

  /// Instagram-style clamped feed aspect ratio: 4:5 (0.8) to 1.91:1.
  /// Falls back to 1:1 when dimensions are unknown (older posts).
  double get displayAspectRatio {
    if (imageWidth <= 0 || imageHeight <= 0) return 1.0;
    return (imageWidth / imageHeight).clamp(0.8, 1.91).toDouble();
  }

  /// Exact unclamped aspect ratio from the image's natural dimensions,
  /// or null when dimensions are unavailable.
  double? get naturalAspectRatio {
    if (imageWidth <= 0 || imageHeight <= 0) return null;
    return imageWidth / imageHeight;
  }

  factory PostItem.fromJson(Map<String, dynamic> json) {
    final author = (json['author'] as Map<String, dynamic>?) ?? const {};
    final rawMedia = json['media'];
    final media = rawMedia is List
        ? rawMedia
            .whereType<Map<String, dynamic>>()
            .map(PostMediaItem.fromJson)
            .toList()
        : const <PostMediaItem>[];
    return PostItem(
      id: json['id'] as String? ?? '',
      caption: json['caption'] as String? ?? '',
      location: json['location'] as String? ?? '',
      imageUrl: json['image_url'] as String? ?? '',
      visibility: json['visibility'] as String? ?? 'default',
      aspectMode: json['aspect_mode'] as String? ?? 'original',
      publishedAt: DateTime.tryParse(json['published_at'] as String? ?? ''),
      imageWidth: (json['image_width'] as num?)?.toInt() ?? 0,
      imageHeight: (json['image_height'] as num?)?.toInt() ?? 0,
      media: media,
      commentsDisabled: json['comments_disabled'] == true,
      hideLikeCount: json['hide_like_count'] == true,
      sharingDisabled: json['sharing_disabled'] == true,
      authorUserId: author['user_id'] as String? ?? '',
      authorUsername: author['username'] as String? ?? '',
      authorDisplayName: author['display_name'] as String? ?? '',
      authorAvatarUrl: author['avatar_url'] as String? ?? '',
      authorIsFollowing: author['is_following'] == true,
      authorFollowRequested: author['follow_requested'] == true,
      authorIsMe: author['is_me'] == true,
      authorIsVerified: author['is_verified'] == true,
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      likeCount: (json['like_count'] as num?)?.toInt() ?? 0,
      commentCount: (json['comment_count'] as num?)?.toInt() ?? 0,
      shareCount: (json['share_count'] as num?)?.toInt() ?? 0,
      liked: json['liked'] == true,
      bookmarked: json['bookmarked'] == true,
    );
  }

  PostItem copyWith({
    String? caption,
    String? location,
    String? visibility,
    bool? commentsDisabled,
    bool? hideLikeCount,
    bool? sharingDisabled,
    bool? authorIsFollowing,
    bool? authorFollowRequested,
    int? likeCount,
    int? commentCount,
    int? shareCount,
    bool? liked,
    bool? bookmarked,
  }) =>
      PostItem(
        id: id,
        caption: caption ?? this.caption,
        location: location ?? this.location,
        imageUrl: imageUrl,
        visibility: visibility ?? this.visibility,
        aspectMode: aspectMode,
        publishedAt: publishedAt,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        media: media,
        commentsDisabled: commentsDisabled ?? this.commentsDisabled,
        hideLikeCount: hideLikeCount ?? this.hideLikeCount,
        sharingDisabled: sharingDisabled ?? this.sharingDisabled,
        authorUserId: authorUserId,
        authorUsername: authorUsername,
        authorDisplayName: authorDisplayName,
        authorAvatarUrl: authorAvatarUrl,
        authorIsFollowing: authorIsFollowing ?? this.authorIsFollowing,
        authorFollowRequested:
            authorFollowRequested ?? this.authorFollowRequested,
        authorIsMe: authorIsMe,
        authorIsVerified: authorIsVerified,
        createdAt: createdAt,
        likeCount: likeCount ?? this.likeCount,
        commentCount: commentCount ?? this.commentCount,
        shareCount: shareCount ?? this.shareCount,
        liked: liked ?? this.liked,
        bookmarked: bookmarked ?? this.bookmarked,
      );
}

class ShareResult {
  final String shareUrl;
  final int shareCount;
  final bool isPrivate;
  final DateTime? expiresAt;
  final String conversationId;
  final String messageId;

  const ShareResult({
    this.shareUrl = '',
    this.shareCount = 0,
    this.isPrivate = false,
    this.expiresAt,
    this.conversationId = '',
    this.messageId = '',
  });

  factory ShareResult.fromJson(Map<String, dynamic> json) => ShareResult(
        shareUrl: json['share_url'] as String? ?? '',
        shareCount: (json['share_count'] as num?)?.toInt() ?? 0,
        isPrivate: json['private'] == true,
        expiresAt: DateTime.tryParse(json['expires_at'] as String? ?? ''),
        conversationId: json['conversation_id'] as String? ?? '',
        messageId: json['message_id'] as String? ?? '',
      );
}

class CommentItem {
  final String id, postId, parentId, body;
  final String authorUserId, authorUsername, authorDisplayName;
  final DateTime? createdAt;
  final bool isMine;
  final int likeCount;
  final bool likedByMe;

  const CommentItem({
    required this.id,
    required this.postId,
    this.parentId = '',
    required this.body,
    required this.authorUserId,
    required this.authorUsername,
    required this.authorDisplayName,
    this.createdAt,
    this.isMine = false,
    this.likeCount = 0,
    this.likedByMe = false,
  });

  CommentItem copyWith({int? likeCount, bool? likedByMe}) => CommentItem(
        id: id,
        postId: postId,
        parentId: parentId,
        body: body,
        authorUserId: authorUserId,
        authorUsername: authorUsername,
        authorDisplayName: authorDisplayName,
        createdAt: createdAt,
        isMine: isMine,
        likeCount: likeCount ?? this.likeCount,
        likedByMe: likedByMe ?? this.likedByMe,
      );

  factory CommentItem.fromJson(Map<String, dynamic> json) {
    final author = (json['author'] as Map<String, dynamic>?) ?? const {};
    return CommentItem(
      id: json['id'] as String? ?? '',
      postId: json['post_id'] as String? ?? '',
      parentId: json['parent_id'] as String? ?? '',
      body: json['body'] as String? ?? '',
      authorUserId: author['user_id'] as String? ?? '',
      authorUsername: author['username'] as String? ?? '',
      authorDisplayName: author['display_name'] as String? ?? '',
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      isMine: json['is_mine'] == true,
      likeCount: (json['like_count'] as num?)?.toInt() ?? 0,
      likedByMe: json['liked_by_me'] == true,
    );
  }
}

class CommentPage {
  final List<CommentItem> comments;
  final String? nextCursor;

  const CommentPage({required this.comments, this.nextCursor});

  factory CommentPage.fromJson(Map<String, dynamic> json) => CommentPage(
        comments: ((json['comments'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(CommentItem.fromJson)
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class PostPage {
  final List<PostItem> posts;
  final String? nextCursor;

  const PostPage({required this.posts, this.nextCursor});

  factory PostPage.fromJson(Map<String, dynamic> json) => PostPage(
        posts: ((json['posts'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(PostItem.fromJson)
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class UserSearchPage {
  final List<UserProfile> users;
  final String? nextCursor;

  const UserSearchPage({required this.users, this.nextCursor});

  factory UserSearchPage.fromJson(Map<String, dynamic> json) => UserSearchPage(
        users: ((json['users'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(UserProfile.fromJson)
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class NotificationPage {
  final List<SocialNotification> notifications;
  final String? nextCursor;

  const NotificationPage({required this.notifications, this.nextCursor});

  factory NotificationPage.fromJson(Map<String, dynamic> json) =>
      NotificationPage(
        notifications: ((json['notifications'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(SocialNotification.fromJson)
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class SocialNotification {
  final String id, type;
  final String actorUserId, actorUsername, actorDisplayName;
  final String? postId, postImageUrl, postCaption, commentPreview;
  final bool read;
  final DateTime? createdAt;

  const SocialNotification({
    required this.id,
    required this.type,
    required this.actorUserId,
    required this.actorUsername,
    required this.actorDisplayName,
    this.postId,
    this.postImageUrl,
    this.postCaption,
    this.commentPreview,
    this.read = false,
    this.createdAt,
  });

  factory SocialNotification.fromJson(Map<String, dynamic> json) {
    final actor = (json['actor'] as Map<String, dynamic>?) ?? const {};
    final post = json['post'] as Map<String, dynamic>?;
    return SocialNotification(
      id: json['id'] as String? ?? '',
      type: json['type'] as String? ?? '',
      actorUserId: actor['user_id'] as String? ?? '',
      actorUsername: actor['username'] as String? ?? '',
      actorDisplayName: actor['display_name'] as String? ?? '',
      postId: post?['id'] as String?,
      postImageUrl: post?['image_url'] as String?,
      postCaption: post?['caption'] as String?,
      commentPreview: json['comment_preview'] as String?,
      read: json['read'] == true,
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
    );
  }

  SocialNotification copyWith({bool? read}) => SocialNotification(
        id: id,
        type: type,
        actorUserId: actorUserId,
        actorUsername: actorUsername,
        actorDisplayName: actorDisplayName,
        postId: postId,
        postImageUrl: postImageUrl,
        postCaption: postCaption,
        commentPreview: commentPreview,
        read: read ?? this.read,
        createdAt: createdAt,
      );
}

class MessagePreview {
  final String id, body, senderId, messageType;
  final bool isMine, read, unsent;
  final DateTime? createdAt;

  const MessagePreview({
    required this.id,
    required this.body,
    required this.senderId,
    required this.isMine,
    required this.read,
    this.messageType = 'text',
    this.unsent = false,
    this.createdAt,
  });

  factory MessagePreview.fromJson(Map<String, dynamic> json) => MessagePreview(
        id: json['id'] as String? ?? '',
        body: json['body'] as String? ?? '',
        senderId: json['sender_id'] as String? ?? '',
        messageType: json['message_type'] as String? ?? 'text',
        unsent: json['unsent'] == true,
        isMine: json['is_mine'] == true,
        read: json['read'] == true,
        createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      );
}

class PresenceUpdate {
  final String userId;
  final bool isActive;
  final DateTime? lastActiveAt;

  const PresenceUpdate({
    required this.userId,
    required this.isActive,
    this.lastActiveAt,
  });
}

class ConversationItem {
  final String id;
  final String peerUserId, peerUsername, peerDisplayName, peerAvatarUrl;
  final MessagePreview? lastMessage;
  final int unreadCount;
  final bool isActive;
  final DateTime? lastActiveAt;
  final DateTime? createdAt, updatedAt;

  const ConversationItem({
    required this.id,
    required this.peerUserId,
    required this.peerUsername,
    required this.peerDisplayName,
    this.peerAvatarUrl = '',
    this.lastMessage,
    this.unreadCount = 0,
    this.isActive = false,
    this.lastActiveAt,
    this.createdAt,
    this.updatedAt,
  });

  ConversationItem copyWith({
    bool? isActive,
    DateTime? lastActiveAt,
  }) =>
      ConversationItem(
        id: id,
        peerUserId: peerUserId,
        peerUsername: peerUsername,
        peerDisplayName: peerDisplayName,
        peerAvatarUrl: peerAvatarUrl,
        lastMessage: lastMessage,
        unreadCount: unreadCount,
        isActive: isActive ?? this.isActive,
        lastActiveAt: lastActiveAt ?? this.lastActiveAt,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

  factory ConversationItem.fromJson(Map<String, dynamic> json) {
    final user = (json['user'] as Map<String, dynamic>?) ?? const {};
    final last = json['last_message'];
    return ConversationItem(
      id: json['id'] as String? ?? '',
      peerUserId: user['user_id'] as String? ?? '',
      peerUsername: user['username'] as String? ?? '',
      peerDisplayName: user['display_name'] as String? ?? '',
      peerAvatarUrl: user['avatar_url'] as String? ?? '',
      lastMessage: last is Map<String, dynamic>
          ? MessagePreview.fromJson(last)
          : null,
      unreadCount: (json['unread_count'] as num?)?.toInt() ?? 0,
      isActive: json['is_active'] as bool? ?? false,
      lastActiveAt: DateTime.tryParse(json['last_active_at'] as String? ?? ''),
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
      updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
    );
  }
}

class ConversationPage {
  final List<ConversationItem> conversations;
  final String? nextCursor;

  const ConversationPage({required this.conversations, this.nextCursor});

  factory ConversationPage.fromJson(Map<String, dynamic> json) =>
      ConversationPage(
        conversations: ((json['conversations'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ConversationItem.fromJson)
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class MessageReactionItem {
  final String emoji;
  final int count;
  final bool isMine;

  const MessageReactionItem({
    required this.emoji,
    required this.count,
    this.isMine = false,
  });

  factory MessageReactionItem.fromJson(Map<String, dynamic> json) =>
      MessageReactionItem(
        emoji: json['emoji'] as String? ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        isMine: json['is_mine'] == true,
      );
}

class MessageReplyPreview {
  final String id, senderId, body, messageType;
  final bool unsent;

  const MessageReplyPreview({
    required this.id,
    required this.senderId,
    required this.body,
    this.messageType = 'text',
    this.unsent = false,
  });

  factory MessageReplyPreview.fromJson(Map<String, dynamic> json) =>
      MessageReplyPreview(
        id: json['id'] as String? ?? '',
        senderId: json['sender_id'] as String? ?? '',
        body: json['body'] as String? ?? '',
        messageType: json['message_type'] as String? ?? 'text',
        unsent: json['unsent'] == true,
      );
}

class MessageSharedPostPreview {
  final String id, authorUsername, authorDisplayName, caption, imageUrl;

  const MessageSharedPostPreview({
    required this.id,
    required this.authorUsername,
    required this.authorDisplayName,
    required this.caption,
    required this.imageUrl,
  });

  factory MessageSharedPostPreview.fromJson(Map<String, dynamic> json) =>
      MessageSharedPostPreview(
        id: json['id'] as String? ?? '',
        authorUsername: json['author_username'] as String? ?? '',
        authorDisplayName: json['author_display_name'] as String? ?? '',
        caption: json['caption'] as String? ?? '',
        imageUrl: json['image_url'] as String? ?? '',
      );
}

class MessageItem {
  final String id, conversationId, senderId, messageType, body, mediaUrl;
  final int mediaWidth, mediaHeight;
  final MessageReplyPreview? replyTo;
  final MessageSharedPostPreview? sharedPost;
  final List<MessageReactionItem> reactions;
  final DateTime? editedAt, createdAt;
  final bool read, isMine, unsent;

  const MessageItem({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.body,
    this.messageType = 'text',
    this.mediaUrl = '',
    this.mediaWidth = 0,
    this.mediaHeight = 0,
    this.replyTo,
    this.sharedPost,
    this.reactions = const [],
    this.editedAt,
    this.unsent = false,
    this.read = false,
    this.isMine = false,
    this.createdAt,
  });

  factory MessageItem.fromJson(Map<String, dynamic> json) {
    final reply = json['reply_to'];
    final shared = json['shared_post'];
    return MessageItem(
      id: json['id'] as String? ?? '',
      conversationId: json['conversation_id'] as String? ?? '',
      senderId: json['sender_id'] as String? ?? '',
      messageType: json['message_type'] as String? ?? 'text',
      body: json['body'] as String? ?? '',
      mediaUrl: json['media_url'] as String? ?? '',
      mediaWidth: (json['media_width'] as num?)?.toInt() ?? 0,
      mediaHeight: (json['media_height'] as num?)?.toInt() ?? 0,
      replyTo: reply is Map<String, dynamic>
          ? MessageReplyPreview.fromJson(reply)
          : null,
      sharedPost: shared is Map<String, dynamic>
          ? MessageSharedPostPreview.fromJson(shared)
          : null,
      reactions: ((json['reactions'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MessageReactionItem.fromJson)
          .toList(),
      editedAt: DateTime.tryParse(json['edited_at'] as String? ?? ''),
      unsent: json['unsent'] == true,
      read: json['read'] == true,
      isMine: json['is_mine'] == true,
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
    );
  }

  MessageItem copyWith({
    bool? read,
    String? body,
    DateTime? editedAt,
    bool? unsent,
    List<MessageReactionItem>? reactions,
  }) =>
      MessageItem(
        id: id,
        conversationId: conversationId,
        senderId: senderId,
        messageType: messageType,
        body: body ?? this.body,
        mediaUrl: mediaUrl,
        mediaWidth: mediaWidth,
        mediaHeight: mediaHeight,
        replyTo: replyTo,
        sharedPost: sharedPost,
        reactions: reactions ?? this.reactions,
        editedAt: editedAt ?? this.editedAt,
        unsent: unsent ?? this.unsent,
        read: read ?? this.read,
        isMine: isMine,
        createdAt: createdAt,
      );
}

class MessagePage {
  final List<MessageItem> messages;
  final String? nextCursor;

  const MessagePage({required this.messages, this.nextCursor});

  factory MessagePage.fromJson(Map<String, dynamic> json) => MessagePage(
        messages: ((json['messages'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(MessageItem.fromJson)
            .toList(),
        nextCursor: json['next_cursor'] as String?,
      );
}

class SocialApi {
  static const int _maxCachedImages = 48;
  static const int _maxCachedImageBytes = 32 * 1024 * 1024;

  final AuthApi auth;
  final LinkedHashMap<String, Uint8List> _imageCache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List>> _imageInFlight = {};
  int _cachedImageBytes = 0;

  SocialApi(this.auth);

  Uint8List? cachedPostImage(String id) {
    final existing = _imageCache.remove(id);
    if (existing != null) {
      // Move to most-recently-used position.
      _imageCache[id] = existing;
    }
    return existing;
  }

  void evictPostImage(String id) {
    final removed = _imageCache.remove(id);
    if (removed != null) _cachedImageBytes -= removed.lengthInBytes;
  }

  void clearImageCache() {
    _imageCache.clear();
    _imageInFlight.clear();
    _cachedImageBytes = 0;
  }

  void _storePostImage(String id, Uint8List bytes) {
    evictPostImage(id);
    if (bytes.lengthInBytes > _maxCachedImageBytes) return;
    _imageCache[id] = bytes;
    _cachedImageBytes += bytes.lengthInBytes;
    while (_imageCache.length > _maxCachedImages ||
        _cachedImageBytes > _maxCachedImageBytes) {
      final oldestKey = _imageCache.keys.first;
      final removed = _imageCache.remove(oldestKey);
      if (removed != null) _cachedImageBytes -= removed.lengthInBytes;
    }
  }

  Future<UserProfile> me() async {
    final response = await auth.authorizedRequest('GET', '/v1/me');
    return UserProfile.fromJson(_expect(response, 200));
  }

  Future<UserProfile> profile(String username) async {
    final response = await auth.authorizedRequest(
        'GET', '/v1/profiles/${Uri.encodeComponent(username.trim())}');
    return UserProfile.fromJson(_expect(response, 200));
  }

  Future<UserProfile> updateProfile({
    String? username,
    String? displayName,
    String? bio,
    bool? isPrivate,
    bool? showActiveStatus,
    String? birthDate,
    bool? onboarded,
  }) async {
    final body = <String, dynamic>{
      if (username != null) 'username': username,
      if (displayName != null) 'display_name': displayName,
      if (bio != null) 'bio': bio,
      if (isPrivate != null) 'is_private': isPrivate,
      if (showActiveStatus != null) 'show_active_status': showActiveStatus,
      if (birthDate != null) 'birth_date': birthDate,
      if (onboarded != null) 'onboarded': onboarded,
    };
    final response = await auth.authorizedRequest('PATCH', '/v1/me',
        bodyBytes: utf8.encode(jsonEncode(body)));
    return UserProfile.fromJson(_expect(response, 200));
  }

  Future<int> likeComment(String commentId) async {
    final response = await auth.authorizedRequest(
        'PUT', '/v1/comments/${Uri.encodeComponent(commentId)}/like');
    return (_expect(response, 200)['like_count'] as num?)?.toInt() ?? 0;
  }

  Future<int> unlikeComment(String commentId) async {
    final response = await auth.authorizedRequest(
        'DELETE', '/v1/comments/${Uri.encodeComponent(commentId)}/like');
    return (_expect(response, 200)['like_count'] as num?)?.toInt() ?? 0;
  }

  Future<void> follow(String username) async {
    final response = await auth.authorizedRequest(
        'POST', '/v1/profiles/${Uri.encodeComponent(username.trim())}/follow');
    _expect(response, 204);
  }

  Future<void> unfollow(String username) async {
    final response = await auth.authorizedRequest('DELETE',
        '/v1/profiles/${Uri.encodeComponent(username.trim())}/follow');
    _expect(response, 204);
  }

  Future<PostPage> feed({String? cursor}) => _posts('/v1/feed', cursor: cursor);

  Future<PostPage> explore({String? cursor}) =>
      _posts('/v1/explore', cursor: cursor);

  Future<PostPage> userPosts(String username, {String? cursor}) =>
      _posts('/v1/profiles/${Uri.encodeComponent(username.trim())}/posts',
          cursor: cursor);

  Future<PostPage> _posts(String path, {String? cursor}) async {
    final uri = Uri(
        path: path,
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return PostPage.fromJson(_expect(response, 200));
  }

  Future<PostItem> createPost({
    required List<int> imageBytes,
    required String filename,
    required String caption,
  }) async {
    final response = await auth.authorizedMultipart('/v1/posts',
        fields: {'caption': caption},
        fileField: 'image',
        fileBytes: imageBytes,
        filename: filename);
    return PostItem.fromJson(_expect(response, 201));
  }

  Future<PostItem> createPostMultiple({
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
  }) async {
    final fields = <String, String>{
      'caption': caption,
      if (commentsDisabled) 'comments_disabled': 'true',
      if (hideLikeCount) 'hide_like_count': 'true',
      if (sharingDisabled) 'sharing_disabled': 'true',
      if (visibility != 'default') 'visibility': visibility,
      if (aspectMode != 'original') 'aspect_mode': aspectMode,
      if (location.trim().isNotEmpty) 'location': location.trim(),
      if (publishedAt != null) 'published_at': publishedAt.toUtc().toIso8601String(),
      if (altTexts != null && altTexts.any((e) => e.trim().isNotEmpty))
        'alt_texts': jsonEncode(altTexts),
    };
    if (images.length == 1 &&
        onProgress == null &&
        !commentsDisabled &&
        !hideLikeCount &&
        !sharingDisabled &&
        visibility == 'default' &&
        aspectMode == 'original' &&
        location.trim().isEmpty &&
        publishedAt == null &&
        (altTexts == null || altTexts.every((e) => e.trim().isEmpty))) {
      return createPost(
        imageBytes: images.first.bytes,
        filename: images.first.filename,
        caption: caption,
      );
    }
    final response = await auth.authorizedMultipartMany(
      '/v1/posts',
      fields: fields,
      fileField: images.length == 1 ? 'image' : 'images',
      files: images,
      onProgress: onProgress,
    );
    return PostItem.fromJson(_expect(response, 201));
  }

  Future<PostItem> updatePost(
    String id, {
    String? caption,
    bool? commentsDisabled,
    bool? hideLikeCount,
    bool? sharingDisabled,
    String? visibility,
    String? location,
  }) async {
    final body = <String, dynamic>{
      if (caption != null) 'caption': caption,
      if (commentsDisabled != null) 'comments_disabled': commentsDisabled,
      if (hideLikeCount != null) 'hide_like_count': hideLikeCount,
      if (sharingDisabled != null) 'sharing_disabled': sharingDisabled,
      if (visibility != null) 'visibility': visibility,
      if (location != null) 'location': location,
    };
    final response = await auth.authorizedRequest(
      'PATCH',
      '/v1/posts/${Uri.encodeComponent(id)}',
      bodyBytes: utf8.encode(jsonEncode(body)),
    );
    return PostItem.fromJson(_expect(response, 200));
  }

  Future<void> deletePost(String id) async {
    final response = await auth.authorizedRequest(
        'DELETE', '/v1/posts/${Uri.encodeComponent(id)}');
    _expect(response, 204);
    evictPostImage(id);
  }

  Future<PostItem> post(String id) async {
    final response = await auth.authorizedRequest('GET', '/v1/posts/${Uri.encodeComponent(id)}');
    return PostItem.fromJson(_expect(response, 200));
  }

  Future<PostItem> updateCaption(String id, String caption) async {
    final response = await auth.authorizedRequest('PATCH', '/v1/posts/${Uri.encodeComponent(id)}',
      bodyBytes: utf8.encode(jsonEncode({'caption': caption})));
    return PostItem.fromJson(_expect(response, 200));
  }

  Uint8List? cachedPostMedia(String id, int index) =>
      index == 0 ? cachedPostImage(id) : cachedPostImage('$id#$index');

  Future<Uint8List> postMediaBytes(String id, int index) {
    if (index == 0) return postImage(id);
    final cacheKey = '$id#$index';
    final cached = cachedPostImage(cacheKey);
    if (cached != null) return Future.value(cached);
    final pending = _imageInFlight[cacheKey];
    if (pending != null) return pending;
    final future = () async {
      final response = await auth.authorizedRequest(
          'GET', '/v1/posts/${Uri.encodeComponent(id)}/media/$index');
      if (response.statusCode != 200) {
        throw SocialException(_errorMessage(response));
      }
      final bytes = response.bodyBytes;
      _storePostImage(cacheKey, bytes);
      return bytes;
    }();
    _imageInFlight[cacheKey] = future;
    return future.whenComplete(() {
      if (identical(_imageInFlight[cacheKey], future)) {
        _imageInFlight.remove(cacheKey);
      }
    });
  }

  Future<Uint8List> postImage(String id) {
    final cached = cachedPostImage(id);
    if (cached != null) return Future.value(cached);
    final pending = _imageInFlight[id];
    if (pending != null) return pending;
    final future = () async {
      final response = await auth.authorizedRequest(
          'GET', '/v1/posts/${Uri.encodeComponent(id)}/image');
      if (response.statusCode != 200) {
        throw SocialException(_errorMessage(response));
      }
      final bytes = response.bodyBytes;
      _storePostImage(id, bytes);
      return bytes;
    }();
    _imageInFlight[id] = future;
    return future.whenComplete(() {
      if (identical(_imageInFlight[id], future)) _imageInFlight.remove(id);
    });
  }

  Future<UserSearchPage> postLikes(String id, {String? cursor}) =>
      _followList('/v1/posts/${Uri.encodeComponent(id)}/likes', cursor: cursor);

  Future<UserSearchPage> followRequests({String? cursor}) =>
      _followList('/v1/follow-requests', cursor: cursor);

  Future<void> respondFollowRequest(String id, {required bool accept}) async {
    final response = await auth.authorizedRequest(accept ? 'POST' : 'DELETE',
      '/v1/follow-requests/${Uri.encodeComponent(id)}');
    _expect(response, 204);
  }

  Future<void> likePost(String id) async {
    final response = await auth.authorizedRequest(
        'POST', '/v1/posts/${Uri.encodeComponent(id)}/like');
    _expect(response, 204);
  }

  Future<void> unlikePost(String id) async {
    final response = await auth.authorizedRequest(
        'DELETE', '/v1/posts/${Uri.encodeComponent(id)}/like');
    _expect(response, 204);
  }

  Future<CommentPage> comments(String postId, {String? cursor}) async {
    final uri = Uri(
        path: '/v1/posts/${Uri.encodeComponent(postId)}/comments',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return CommentPage.fromJson(_expect(response, 200));
  }

  Future<UserSearchPage> searchUsers(String query, {String? cursor}) async {
    final uri = Uri(
        path: '/v1/search/users',
        queryParameters: {'q': query, if (cursor != null) 'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return UserSearchPage.fromJson(_expect(response, 200));
  }

  Future<NotificationPage> notifications({String? cursor}) async {
    final uri = Uri(
        path: '/v1/notifications',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return NotificationPage.fromJson(_expect(response, 200));
  }

  Future<int> unreadNotifications() async {
    final response = await auth.authorizedRequest(
        'GET', '/v1/notifications/unread-count');
    final data = _expect(response, 200);
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  Future<void> markNotificationsRead({String? id}) async {
    final body = <String, dynamic>{if (id != null) 'id': id};
    final response = await auth.authorizedRequest(
        'POST', '/v1/notifications/read',
        bodyBytes: utf8.encode(jsonEncode(body)));
    _expect(response, 204);
  }

  Future<ConversationPage> conversations({String? cursor}) async {
    final uri = Uri(
        path: '/v1/conversations',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return ConversationPage.fromJson(_expect(response, 200));
  }

  Future<int> unreadMessages() async {
    final response = await auth.authorizedRequest(
        'GET', '/v1/conversations/unread-count');
    final data = _expect(response, 200);
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  Future<ConversationItem> conversation(String id) async {
    final response = await auth.authorizedRequest(
        'GET', '/v1/conversations/${Uri.encodeComponent(id)}');
    return ConversationItem.fromJson(_expect(response, 200));
  }

  Future<ConversationItem> createConversation(String username) async {
    final response = await auth.authorizedRequest('POST', '/v1/conversations',
        bodyBytes: utf8.encode(jsonEncode({'username': username.trim()})));
    return ConversationItem.fromJson(_expect(response, 200));
  }

  Future<MessagePage> messages(String conversationId,
      {String? cursor}) async {
    final uri = Uri(
        path: '/v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return MessagePage.fromJson(_expect(response, 200));
  }

  Future<MessageItem> sendMessage(
    String conversationId,
    String body, {
    String? replyToId,
  }) async {
    final payload = <String, dynamic>{'body': body};
    if (replyToId != null && replyToId.isNotEmpty) {
      payload['reply_to_id'] = replyToId;
    }
    final response = await auth.authorizedRequest(
        'POST',
        '/v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        bodyBytes: utf8.encode(jsonEncode(payload)));
    return MessageItem.fromJson(_expect(response, 201));
  }

  Future<MessageItem> sendMediaMessage(
    String conversationId, {
    required Uint8List imageBytes,
    required String filename,
    String caption = '',
    String? replyToId,
    String? kind,
  }) async {
    final fields = <String, String>{};
    if (caption.trim().isNotEmpty) fields['caption'] = caption.trim();
    if (replyToId != null && replyToId.isNotEmpty) {
      fields['reply_to_id'] = replyToId;
    }
    if (kind != null && kind.isNotEmpty) fields['kind'] = kind;
    final response = await auth.authorizedMultipart(
      '/v1/conversations/${Uri.encodeComponent(conversationId)}/media',
      fields: fields,
      fileField: 'media',
      fileBytes: imageBytes,
      filename: filename,
      timeout: const Duration(seconds: 90),
    );
    return MessageItem.fromJson(_expect(response, 201));
  }

  Future<MessageItem> forwardMessage(
    String messageId,
    String targetConversationId,
  ) async {
    final response = await auth.authorizedRequest(
      'POST',
      '/v1/messages/${Uri.encodeComponent(messageId)}/forward',
      bodyBytes:
          utf8.encode(jsonEncode({'conversation_id': targetConversationId})),
    );
    return MessageItem.fromJson(_expect(response, 201));
  }

  Future<Uint8List> messageMedia(String messageId) async {
    final response = await auth.authorizedRequest(
      'GET',
      '/v1/messages/${Uri.encodeComponent(messageId)}/media',
    );
    if (response.statusCode != 200) {
      _expect(response, 200);
    }
    return response.bodyBytes;
  }

  Future<MessageItem> editMessage(String messageId, String body) async {
    final response = await auth.authorizedRequest(
      'PATCH',
      '/v1/messages/${Uri.encodeComponent(messageId)}',
      bodyBytes: utf8.encode(jsonEncode({'body': body})),
    );
    return MessageItem.fromJson(_expect(response, 200));
  }

  Future<MessageItem> unsendMessage(String messageId) async {
    final response = await auth.authorizedRequest(
      'DELETE',
      '/v1/messages/${Uri.encodeComponent(messageId)}',
    );
    return MessageItem.fromJson(_expect(response, 200));
  }

  Future<MessageItem> setMessageReaction(
      String messageId, String emoji) async {
    final response = await auth.authorizedRequest(
      'PUT',
      '/v1/messages/${Uri.encodeComponent(messageId)}/reaction',
      bodyBytes: utf8.encode(jsonEncode({'emoji': emoji})),
    );
    return MessageItem.fromJson(_expect(response, 200));
  }

  Future<MessageItem> removeMessageReaction(String messageId) async {
    final response = await auth.authorizedRequest(
      'DELETE',
      '/v1/messages/${Uri.encodeComponent(messageId)}/reaction',
    );
    return MessageItem.fromJson(_expect(response, 200));
  }

  Future<void> sendTyping(String conversationId) async {
    try {
      await auth.authorizedRequest(
        'POST',
        '/v1/conversations/${Uri.encodeComponent(conversationId)}/typing',
      );
    } catch (_) {
      // Best-effort ephemeral typing indicator.
    }
  }

  Future<void> registerDevice(String token, {String platform = 'android'}) async {
    try {
      await auth.authorizedRequest(
        'POST',
        '/v1/devices',
        bodyBytes: utf8.encode(jsonEncode({'token': token, 'platform': platform})),
      );
    } catch (_) {
      // Best-effort push registration.
    }
  }

  Future<void> unregisterDevice(String token) async {
    try {
      await auth.authorizedRequest(
        'DELETE',
        '/v1/devices',
        bodyBytes: utf8.encode(jsonEncode({'token': token})),
      );
    } catch (_) {
      // Best-effort cleanup on logout.
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    final response = await auth.authorizedRequest(
        'POST', '/v1/conversations/${Uri.encodeComponent(conversationId)}/read');
    _expect(response, 204);
  }

  Future<CommentItem> addComment(
    String postId,
    String body, {
    String? parentId,
  }) async {
    final payload = <String, dynamic>{
      'body': body,
      if (parentId != null && parentId.isNotEmpty) 'parent_id': parentId,
    };
    final response = await auth.authorizedRequest(
        'POST', '/v1/posts/${Uri.encodeComponent(postId)}/comments',
        bodyBytes: utf8.encode(jsonEncode(payload)));
    return CommentItem.fromJson(_expect(response, 201));
  }

  Future<PostPage> exploreByTag(String tag, {String? cursor}) {
    final clean = tag.trim().replaceFirst(RegExp(r'^#+'), '');
    return _posts('/v1/explore?tag=${Uri.encodeQueryComponent(clean)}',
        cursor: cursor);
  }

  Future<List<MessageItem>> searchMessages(
      String conversationId, String query) async {
    final response = await auth.authorizedRequest(
      'GET',
      '/v1/conversations/${Uri.encodeComponent(conversationId)}/search?q=${Uri.encodeQueryComponent(query.trim())}',
    );
    final raw = _expect(response, 200)['messages'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(MessageItem.fromJson)
        .toList();
  }

  Future<Map<String, bool>> notificationPrefs() async {
    final response =
        await auth.authorizedRequest('GET', '/v1/me/notification-prefs');
    final json = _expect(response, 200);
    return {
      'likes': json['likes'] as bool? ?? true,
      'comments': json['comments'] as bool? ?? true,
      'follows': json['follows'] as bool? ?? true,
      'dms': json['dms'] as bool? ?? true,
    };
  }

  Future<Map<String, bool>> updateNotificationPrefs(
      Map<String, bool> patch) async {
    final response = await auth.authorizedRequest(
      'PATCH',
      '/v1/me/notification-prefs',
      bodyBytes: utf8.encode(jsonEncode(patch)),
    );
    final json = _expect(response, 200);
    return {
      'likes': json['likes'] as bool? ?? true,
      'comments': json['comments'] as bool? ?? true,
      'follows': json['follows'] as bool? ?? true,
      'dms': json['dms'] as bool? ?? true,
    };
  }

  Future<void> deleteComment(String id) async {
    final response = await auth.authorizedRequest(
        'DELETE', '/v1/comments/${Uri.encodeComponent(id)}');
    _expect(response, 204);
  }

  Future<UserProfile> uploadAvatar({
    required List<int> imageBytes,
    required String filename,
  }) async {
    final response = await auth.authorizedMultipart('/v1/me/avatar',
        method: 'PUT',
        fields: const {},
        fileField: 'image',
        fileBytes: imageBytes,
        filename: filename);
    return UserProfile.fromJson(_expect(response, 200));
  }

  Future<UserProfile> deleteAvatar() async {
    final response = await auth.authorizedRequest('DELETE', '/v1/me/avatar');
    return UserProfile.fromJson(_expect(response, 200));
  }

  Future<void> block(String username) async {
    final response = await auth.authorizedRequest(
        'POST', '/v1/profiles/${Uri.encodeComponent(username.trim())}/block');
    _expect(response, 204);
  }

  Future<void> unblock(String username) async {
    final response = await auth.authorizedRequest('DELETE',
        '/v1/profiles/${Uri.encodeComponent(username.trim())}/block');
    _expect(response, 204);
  }

  Future<UserSearchPage> followers(String username, {String? cursor}) =>
      _followList(
          '/v1/profiles/${Uri.encodeComponent(username.trim())}/followers',
          cursor: cursor);

  Future<UserSearchPage> following(String username, {String? cursor}) =>
      _followList(
          '/v1/profiles/${Uri.encodeComponent(username.trim())}/following',
          cursor: cursor);

  Future<UserSearchPage> _followList(String path, {String? cursor}) async {
    final uri = Uri(
        path: path,
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await auth.authorizedRequest('GET', uri.toString());
    return UserSearchPage.fromJson(_expect(response, 200));
  }

  Future<void> bookmarkPost(String id) async {
    final response = await auth.authorizedRequest(
        'POST', '/v1/posts/${Uri.encodeComponent(id)}/bookmark');
    _expect(response, 204);
  }

  Future<void> unbookmarkPost(String id) async {
    final response = await auth.authorizedRequest(
        'DELETE', '/v1/posts/${Uri.encodeComponent(id)}/bookmark');
    _expect(response, 204);
  }

  Future<ShareResult> sharePost(
    String id, {
    String channel = 'external',
    String? recipientUsername,
  }) async {
    final body = <String, dynamic>{
      'channel': channel,
      if (recipientUsername != null && recipientUsername.trim().isNotEmpty)
        'recipient_username': recipientUsername.trim(),
    };
    final response = await auth.authorizedRequest(
      'POST',
      '/v1/posts/${Uri.encodeComponent(id)}/share',
      bodyBytes: utf8.encode(jsonEncode(body)),
    );
    return ShareResult.fromJson(_expect(response, 200));
  }

  Future<void> revokeShareLinks(String id) async {
    final response = await auth.authorizedRequest(
      'DELETE',
      '/v1/posts/${Uri.encodeComponent(id)}/share-links',
    );
    _expect(response, 204);
  }

  Future<PostPage> bookmarks({String? cursor}) =>
      _posts('/v1/bookmarks', cursor: cursor);

  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
  }) async {
    final response = await auth.authorizedRequest('POST', '/v1/reports',
        bodyBytes: utf8.encode(jsonEncode({
          'target_type': targetType,
          'target_id': targetId,
          'reason': reason,
        })));
    _expect(response, 201);
  }

  Future<List<StoryGroup>> storyTray() async {
    final response = await auth.authorizedRequest('GET', '/v1/stories/tray');
    final data = _expect(response, 200);
    final raw = data['groups'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StoryGroup.fromJson)
        .toList();
  }

  Future<List<StoryItem>> userStories(String userId) async {
    final response = await auth.authorizedRequest(
      'GET',
      '/v1/users/${Uri.encodeComponent(userId)}/stories',
    );
    final data = _expect(response, 200);
    final raw = data['stories'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StoryItem.fromJson)
        .toList();
  }

  Future<StoryItem> createStory({
    required List<int> bytes,
    required String filename,
    String caption = '',
    void Function(int sent, int total)? onProgress,
  }) async {
    final response = await auth.authorizedMultipartMany(
      '/v1/stories',
      fields: {
        if (caption.trim().isNotEmpty) 'caption': caption.trim(),
      },
      fileField: 'media',
      files: [(bytes: bytes, filename: filename)],
      onProgress: onProgress,
    );
    return StoryItem.fromJson(_expect(response, 201));
  }

  Future<void> markStoryViewed(String storyId) async {
    final response = await auth.authorizedRequest(
      'POST',
      '/v1/stories/${Uri.encodeComponent(storyId)}/view',
    );
    _expect(response, 204);
  }

  Future<void> reactToStory(String storyId, String emoji) async {
    final response = await auth.authorizedRequest(
      'POST',
      '/v1/stories/${Uri.encodeComponent(storyId)}/react',
      bodyBytes: utf8.encode(jsonEncode({'emoji': emoji})),
    );
    _expect(response, 204);
  }

  Future<void> removeStoryReaction(String storyId) async {
    final response = await auth.authorizedRequest(
      'DELETE',
      '/v1/stories/${Uri.encodeComponent(storyId)}/react',
    );
    _expect(response, 204);
  }

  Future<List<StoryViewer>> storyViewers(String storyId) async {
    final response = await auth.authorizedRequest(
      'GET',
      '/v1/stories/${Uri.encodeComponent(storyId)}/viewers',
    );
    final data = _expect(response, 200);
    final raw = data['viewers'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(StoryViewer.fromJson)
        .toList();
  }

  Future<void> deleteStory(String storyId) async {
    final response = await auth.authorizedRequest(
      'DELETE',
      '/v1/stories/${Uri.encodeComponent(storyId)}',
    );
    _expect(response, 204);
  }

  Map<String, dynamic> _expect(http.Response response, int status) {
    if (response.statusCode == status) {
      if (status == 204) return const {};
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const SocialException('Unexpected response from the server.');
    }
    throw SocialException(_errorMessage(response));
  }

  String _errorMessage(http.Response response) {
    String? code;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) code = decoded['error'] as String?;
    } catch (_) {}
    switch (code) {
      case 'username_taken':
        return 'That username is already taken.';
      case 'invalid_username':
        return 'Use 3–30 lowercase letters, numbers, or underscores for the username.';
      case 'invalid_display_name':
        return 'Display name must be 60 characters or fewer.';
      case 'invalid_bio':
        return 'Bio must be 300 characters or fewer.';
      case 'invalid_caption':
        return 'Caption must be 2,200 characters or fewer.';
      case 'invalid_comment':
        return 'Comment must be 1–1,000 characters.';
      case 'invalid_message':
        return 'Message must be 1–2,000 characters.';
      case 'invalid_query':
        return 'Search for 1–50 characters.';
      case 'image_too_large':
        return 'Choose an image under 5 MB.';
      case 'invalid_image':
        return 'Choose a valid JPEG or PNG image.';
      case 'image_required':
        return 'Choose a photo first.';
      case 'media_not_configured':
        return 'Photo uploads are not available right now.';
      case 'cannot_follow_self':
        return 'You cannot follow yourself.';
      case 'cannot_block_self':
        return 'You cannot block yourself.';
      case 'cannot_message_self':
        return 'You cannot message yourself.';
      case 'invalid_report':
        return 'Enter a reason between 1 and 500 characters.';
      case 'not_found':
        return 'That profile, post, or conversation was not found.';
      default:
        return 'Could not complete the request. Please try again.';
    }
  }
}

class SocialException implements Exception {
  final String message;
  const SocialException(this.message);
  @override
  String toString() => message;
}

class StoryItem {
  const StoryItem({
    required this.id,
    required this.userId,
    required this.mediaType,
    required this.contentType,
    required this.mediaUrl,
    required this.width,
    required this.height,
    required this.caption,
    required this.createdAt,
    required this.expiresAt,
    required this.viewed,
    required this.viewerCount,
    required this.reactionCount,
    required this.myReaction,
    required this.isOwner,
  });

  final String id;
  final String userId;
  final String mediaType;
  final String contentType;
  final String mediaUrl;
  final int width;
  final int height;
  final String caption;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool viewed;
  final int viewerCount;
  final int reactionCount;
  final String myReaction;
  final bool isOwner;

  bool get isVideo => mediaType == 'video';

  StoryItem copyWith({
    bool? viewed,
    int? viewerCount,
    int? reactionCount,
    String? myReaction,
  }) =>
      StoryItem(
        id: id,
        userId: userId,
        mediaType: mediaType,
        contentType: contentType,
        mediaUrl: mediaUrl,
        width: width,
        height: height,
        caption: caption,
        createdAt: createdAt,
        expiresAt: expiresAt,
        viewed: viewed ?? this.viewed,
        viewerCount: viewerCount ?? this.viewerCount,
        reactionCount: reactionCount ?? this.reactionCount,
        myReaction: myReaction ?? this.myReaction,
        isOwner: isOwner,
      );

  factory StoryItem.fromJson(Map<String, dynamic> j) => StoryItem(
        id: j['id'] as String? ?? '',
        userId: j['user_id'] as String? ?? '',
        mediaType: j['media_type'] as String? ?? 'image',
        contentType: j['content_type'] as String? ?? 'image/jpeg',
        mediaUrl: j['media_url'] as String? ?? '',
        width: (j['width'] as num?)?.toInt() ?? 0,
        height: (j['height'] as num?)?.toInt() ?? 0,
        caption: j['caption'] as String? ?? '',
        createdAt:
            DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
        expiresAt:
            DateTime.tryParse(j['expires_at'] as String? ?? '') ?? DateTime.now(),
        viewed: j['viewed'] as bool? ?? false,
        viewerCount: (j['viewer_count'] as num?)?.toInt() ?? 0,
        reactionCount: (j['reaction_count'] as num?)?.toInt() ?? 0,
        myReaction: j['my_reaction'] as String? ?? '',
        isOwner: j['is_owner'] as bool? ?? false,
      );
}

class StoryGroup {
  const StoryGroup({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.avatarUrl,
    required this.isVerified,
    required this.isSelf,
    required this.hasUnseen,
    required this.latestAt,
    required this.stories,
  });

  final String userId;
  final String username;
  final String displayName;
  final String avatarUrl;
  final bool isVerified;
  final bool isSelf;
  final bool hasUnseen;
  final DateTime latestAt;
  final List<StoryItem> stories;

  factory StoryGroup.fromJson(Map<String, dynamic> j) => StoryGroup(
        userId: j['user_id'] as String? ?? '',
        username: j['username'] as String? ?? '',
        displayName: j['display_name'] as String? ?? '',
        avatarUrl: j['avatar_url'] as String? ?? '',
        isVerified: j['is_verified'] as bool? ?? false,
        isSelf: j['is_self'] as bool? ?? false,
        hasUnseen: j['has_unseen'] as bool? ?? false,
        latestAt:
            DateTime.tryParse(j['latest_at'] as String? ?? '') ?? DateTime.now(),
        stories: (j['stories'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StoryItem.fromJson)
            .toList(),
      );
}

class StoryViewer {
  const StoryViewer({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.avatarUrl,
    required this.isVerified,
    required this.viewedAt,
    required this.emoji,
  });

  final String userId;
  final String username;
  final String displayName;
  final String avatarUrl;
  final bool isVerified;
  final DateTime viewedAt;
  final String emoji;

  factory StoryViewer.fromJson(Map<String, dynamic> j) => StoryViewer(
        userId: j['user_id'] as String? ?? '',
        username: j['username'] as String? ?? '',
        displayName: j['display_name'] as String? ?? '',
        avatarUrl: j['avatar_url'] as String? ?? '',
        isVerified: j['is_verified'] as bool? ?? false,
        viewedAt:
            DateTime.tryParse(j['viewed_at'] as String? ?? '') ?? DateTime.now(),
        emoji: j['emoji'] as String? ?? '',
      );
}
