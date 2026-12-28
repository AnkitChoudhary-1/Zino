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
  final bool supportsDelivery;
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
    this.supportsDelivery = false,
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
        supportsDelivery: json['delivery_version'] == 1,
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

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'username': username,
        'display_name': displayName,
        'bio': bio,
        'avatar_url': avatarUrl,
        'follower_count': followerCount,
        'following_count': followingCount,
        'post_count': postCount,
        'is_following': isFollowing,
        'is_blocked': isBlocked,
        'is_private': isPrivate,
        'show_active_status': showActiveStatus,
        'is_verified': isVerified,
        'onboarded': onboarded,
        'birth_date': birthDate,
        'follow_requested': followRequested,
        'can_view_content': canViewContent,
        'is_me': isMe,
        if (createdAt != null) 'created_at': createdAt!.toUtc().toIso8601String(),
      };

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
        supportsDelivery: supportsDelivery,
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'caption': caption,
        'location': location,
        'image_url': imageUrl,
        'visibility': visibility,
        'aspect_mode': aspectMode,
        if (publishedAt != null)
          'published_at': publishedAt!.toUtc().toIso8601String(),
        'image_width': imageWidth,
        'image_height': imageHeight,
        'media': media
            .map((m) => {
                  'url': m.url,
                  'width': m.width,
                  'height': m.height,
                  'content_type': m.contentType,
                  'alt_text': m.altText,
                })
            .toList(),
        'comments_disabled': commentsDisabled,
        'hide_like_count': hideLikeCount,
        'sharing_disabled': sharingDisabled,
        'author': {
          'user_id': authorUserId,
          'username': authorUsername,
          'display_name': authorDisplayName,
          'avatar_url': authorAvatarUrl,
          'is_following': authorIsFollowing,
          'follow_requested': authorFollowRequested,
          'is_me': authorIsMe,
          'is_verified': authorIsVerified,
        },
        if (createdAt != null) 'created_at': createdAt!.toUtc().toIso8601String(),
        'like_count': likeCount,
        'comment_count': commentCount,
        'share_count': shareCount,
        'liked': liked,
        'bookmarked': bookmarked,
      };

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
