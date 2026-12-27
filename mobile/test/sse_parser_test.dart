import 'package:flutter_test/flutter_test.dart';
import 'package:social_app/features/shell/home_shell.dart';

void main() {
  test('parses message.new event', () {
    final evt = parseSseLine(
      'data: {"type":"message.new","conversation_id":"c1","message_id":"m1","sender_id":"u1"}',
    );
    expect(evt, isNotNull);
    expect(evt!.type, 'message.new');
    expect(evt.conversationId, 'c1');
    expect(evt.messageId, 'm1');
    expect(evt.senderId, 'u1');
  });

  test('parses message.updated event', () {
    final evt = parseSseLine(
      'data: {"type":"message.updated","conversation_id":"c1","message_id":"m2"}',
    );
    expect(evt, isNotNull);
    expect(evt!.type, 'message.updated');
    expect(evt.messageId, 'm2');
  });

  test('parses message.read event', () {
    final evt = parseSseLine(
      'data: {"type":"message.read","conversation_id":"c9","sender_id":"u2"}',
    );
    expect(evt, isNotNull);
    expect(evt!.type, 'message.read');
    expect(evt.conversationId, 'c9');
    expect(evt.senderId, 'u2');
  });

  test('returns null on malformed JSON', () {
    expect(parseSseLine('data: {not valid json'), isNull);
    expect(parseSseLine('data: ["array-not-object"]'), isNull);
  });

  test('returns null on empty data and non-data lines', () {
    expect(parseSseLine('data:'), isNull);
    expect(parseSseLine('data:   '), isNull);
    expect(parseSseLine(': ping'), isNull);
    expect(parseSseLine('id: 42'), isNull);
    expect(parseSseLine(''), isNull);
  });
}
