import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:social_app/data/models/message_models.dart';
import 'package:social_app/features/chat/chat_controller.dart';

class _FakeChatTransport implements ChatTransport {
  final Completer<MessageItem> sendCompleter = Completer<MessageItem>();
  int markReadCalls = 0;

  @override
  Future<MessageItem> sendMessage(
    String conversationId,
    String body, {
    String? replyToId,
  }) =>
      sendCompleter.future;

  @override
  Future<void> markConversationRead(String conversationId) async {
    markReadCalls++;
  }
}

void main() {
  test('send -> optimistic append -> ack -> read transitions', () async {
    final fake = _FakeChatTransport();
    final ctrl = ChatController(conversationId: 'conv-1', transport: fake);

    final sendFuture = ctrl.send('hello world');

    // Optimistic entry appended immediately before server responds.
    expect(ctrl.messages.length, 1);
    expect(ctrl.messages.first.id, startsWith('temp-'));
    expect(ctrl.messages.first.body, 'hello world');
    expect(ctrl.messages.first.isMine, isTrue);
    expect(ctrl.messages.first.read, isFalse);

    // Server acknowledges with persisted id.
    fake.sendCompleter.complete(
      MessageItem(
        id: 'srv-100',
        conversationId: 'conv-1',
        senderId: 'me',
        body: 'hello world',
        createdAt: DateTime.utc(2026, 12, 27),
        isMine: true,
        read: false,
      ),
    );
    final acked = await sendFuture;
    expect(acked.id, 'srv-100');
    expect(ctrl.messages.length, 1);
    expect(ctrl.messages.first.id, 'srv-100');
    expect(ctrl.messages.first.read, isFalse);

    // Peer read receipt flips read to true.
    ctrl.applyPeerRead();
    expect(ctrl.messages.first.read, isTrue);

    await ctrl.markRead();
    expect(fake.markReadCalls, 1);
  });

  test('failed send rolls back optimistic message', () async {
    final fake = _FakeChatTransport();
    final ctrl = ChatController(conversationId: 'conv-1', transport: fake);

    final sendFuture = ctrl.send('will fail');
    expect(ctrl.messages.length, 1);

    fake.sendCompleter.completeError(Exception('network down'));
    await expectLater(sendFuture, throwsException);
    expect(ctrl.messages, isEmpty);
  });
}
