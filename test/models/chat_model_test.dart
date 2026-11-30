import 'package:flutter_test/flutter_test.dart';
import 'package:task_mate_v4/models/chat_model.dart';

void main() {
  test('audio message metadata survives local serialization', () {
    final message = ChatMessage(
      id: 'audio-1',
      senderId: 'alice',
      text: '',
      sentAt: DateTime.utc(2026, 11, 29, 12),
      type: ChatMessageType.audio,
      audioUrl: 'https://res.cloudinary.com/mr5ddhj5/video/upload/voice.m4a',
      audioDurationSeconds: 23,
      isRead: true,
    );

    final restored = ChatMessage.fromJson(message.toJson());
    expect(restored.id, message.id);
    expect(restored.senderId, message.senderId);
    expect(restored.type, ChatMessageType.audio);
    expect(restored.audioUrl, message.audioUrl);
    expect(restored.audioDurationSeconds, 23);
    expect(restored.isRead, isTrue);
  });

  test('legacy text message data still defaults to the text type', () {
    final restored = ChatMessage.fromJson({
      'id': 'text-1',
      'senderId': 'alice',
      'text': 'Hello',
      'sentAt': DateTime.utc(2026, 11, 29, 12).toIso8601String(),
    });

    expect(restored.type, ChatMessageType.text);
    expect(restored.text, 'Hello');
    expect(restored.audioUrl, isNull);
  });
}
