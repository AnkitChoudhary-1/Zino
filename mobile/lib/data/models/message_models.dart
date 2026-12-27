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

