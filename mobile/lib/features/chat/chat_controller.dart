import '../../data/models/message_models.dart';

/// Minimal interface implemented by [MessagesApi] / fakes for testing.
abstract interface class ChatTransport {
  Future<MessageItem> sendMessage(
    String conversationId,
    String body, {
    String? replyToId,
  });

  Future<void> markConversationRead(String conversationId);
}

/// Testable state machine for direct-message sending, optimistic append,
/// server acknowledgment, and read-receipt transitions.
class ChatController {
  ChatController({
    required this.conversationId,
    required this.transport,
    List<MessageItem> initialMessages = const [],
  }) : messages = List<MessageItem>.from(initialMessages);

  final String conversationId;
  final ChatTransport transport;
  final List<MessageItem> messages;
  int _tempSeq = 0;

  /// Appends an optimistic local message, sends it to [transport], and replaces
  /// the optimistic entry with the server-acknowledged [MessageItem].
  /// Removes the optimistic entry and rethrows if the send fails.
  Future<MessageItem> send(String body, {String? replyToId}) async {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Message body cannot be empty');
    }
    final tempId = 'temp-${++_tempSeq}';
    final optimistic = MessageItem(
      id: tempId,
      conversationId: conversationId,
      senderId: 'me',
      body: trimmed,
      createdAt: DateTime.now().toUtc(),
      isMine: true,
      read: false,
    );
    messages.add(optimistic);
    try {
      final acked = await transport.sendMessage(
        conversationId,
        trimmed,
        replyToId: replyToId,
      );
      final idx = messages.indexWhere((m) => m.id == tempId);
      if (idx >= 0) {
        messages[idx] = acked;
      } else {
        messages.add(acked);
      }
      return acked;
    } catch (_) {
      messages.removeWhere((m) => m.id == tempId);
      rethrow;
    }
  }

  /// Marks all outgoing messages in this conversation as read (e.g. on SSE
  /// `message.read` event).
  void applyPeerRead() {
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (m.isMine && !m.read) {
        messages[i] = m.copyWith(read: true);
      }
    }
  }

  /// Calls the transport to acknowledge incoming messages as read.
  Future<void> markRead() => transport.markConversationRead(conversationId);
}
