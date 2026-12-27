import 'dart:convert';
import 'dart:typed_data';

import '../api_transport.dart';
import '../models/message_models.dart';

class MessagesApi {
  const MessagesApi(this.transport);

  final ApiTransport transport;

  Future<ConversationPage> conversations({String? cursor}) async {
    final uri = Uri(
        path: '/v1/conversations',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await transport.auth.authorizedRequest('GET', uri.toString());
    return ConversationPage.fromJson(transport.expect(response, 200));
  }

  Future<int> unreadMessages() async {
    final response = await transport.auth.authorizedRequest(
        'GET', '/v1/conversations/unread-count');
    final data = transport.expect(response, 200);
    return (data['count'] as num?)?.toInt() ?? 0;
  }

  Future<ConversationItem> conversation(String id) async {
    final response = await transport.auth.authorizedRequest(
        'GET', '/v1/conversations/${Uri.encodeComponent(id)}');
    return ConversationItem.fromJson(transport.expect(response, 200));
  }

  Future<ConversationItem> createConversation(String username) async {
    final response = await transport.auth.authorizedRequest('POST', '/v1/conversations',
        bodyBytes: utf8.encode(jsonEncode({'username': username.trim()})));
    return ConversationItem.fromJson(transport.expect(response, 200));
  }

  Future<MessagePage> messages(String conversationId,
      {String? cursor}) async {
    final uri = Uri(
        path: '/v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        queryParameters: cursor == null ? null : {'cursor': cursor});
    final response = await transport.auth.authorizedRequest('GET', uri.toString());
    return MessagePage.fromJson(transport.expect(response, 200));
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
    final response = await transport.auth.authorizedRequest(
        'POST',
        '/v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        bodyBytes: utf8.encode(jsonEncode(payload)));
    return MessageItem.fromJson(transport.expect(response, 201));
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
    final response = await transport.auth.authorizedMultipart(
      '/v1/conversations/${Uri.encodeComponent(conversationId)}/media',
      fields: fields,
      fileField: 'media',
      fileBytes: imageBytes,
      filename: filename,
      timeout: const Duration(seconds: 90),
    );
    return MessageItem.fromJson(transport.expect(response, 201));
  }

  Future<MessageItem> forwardMessage(
    String messageId,
    String targetConversationId,
  ) async {
    final response = await transport.auth.authorizedRequest(
      'POST',
      '/v1/messages/${Uri.encodeComponent(messageId)}/forward',
      bodyBytes:
          utf8.encode(jsonEncode({'conversation_id': targetConversationId})),
    );
    return MessageItem.fromJson(transport.expect(response, 201));
  }

  Future<Uint8List> messageMedia(String messageId) async {
    final response = await transport.auth.authorizedRequest(
      'GET',
      '/v1/messages/${Uri.encodeComponent(messageId)}/media',
    );
    if (response.statusCode != 200) {
      transport.expect(response, 200);
    }
    return response.bodyBytes;
  }

  Future<MessageItem> editMessage(String messageId, String body) async {
    final response = await transport.auth.authorizedRequest(
      'PATCH',
      '/v1/messages/${Uri.encodeComponent(messageId)}',
      bodyBytes: utf8.encode(jsonEncode({'body': body})),
    );
    return MessageItem.fromJson(transport.expect(response, 200));
  }

  Future<MessageItem> unsendMessage(String messageId) async {
    final response = await transport.auth.authorizedRequest(
      'DELETE',
      '/v1/messages/${Uri.encodeComponent(messageId)}',
    );
    return MessageItem.fromJson(transport.expect(response, 200));
  }

  Future<MessageItem> setMessageReaction(
      String messageId, String emoji) async {
    final response = await transport.auth.authorizedRequest(
      'PUT',
      '/v1/messages/${Uri.encodeComponent(messageId)}/reaction',
      bodyBytes: utf8.encode(jsonEncode({'emoji': emoji})),
    );
    return MessageItem.fromJson(transport.expect(response, 200));
  }

  Future<MessageItem> removeMessageReaction(String messageId) async {
    final response = await transport.auth.authorizedRequest(
      'DELETE',
      '/v1/messages/${Uri.encodeComponent(messageId)}/reaction',
    );
    return MessageItem.fromJson(transport.expect(response, 200));
  }

  Future<void> sendTyping(String conversationId) async {
    try {
      await transport.auth.authorizedRequest(
        'POST',
        '/v1/conversations/${Uri.encodeComponent(conversationId)}/typing',
      );
    } catch (_) {
      // Best-effort ephemeral typing indicator.
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    final response = await transport.auth.authorizedRequest(
        'POST', '/v1/conversations/${Uri.encodeComponent(conversationId)}/read');
    transport.expect(response, 204);
  }

  Future<List<MessageItem>> searchMessages(
      String conversationId, String query) async {
    final response = await transport.auth.authorizedRequest(
      'GET',
      '/v1/conversations/${Uri.encodeComponent(conversationId)}/search?q=${Uri.encodeQueryComponent(query.trim())}',
    );
    final raw = transport.expect(response, 200)['messages'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(MessageItem.fromJson)
        .toList();
  }

}
