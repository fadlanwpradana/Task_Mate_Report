import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:task_mate_v4/features/chat/services/audio_message_delivery.dart';
import 'package:task_mate_v4/features/community/services/cloudinary_service.dart';

void main() {
  late Directory directory;
  late File audioFile;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('taskmate-delivery-');
    audioFile = File('${directory.path}${Platform.pathSeparator}voice.m4a');
    await audioFile.writeAsBytes([
      0,
      0,
      0,
      12,
      0x66,
      0x74,
      0x79,
      0x70,
      0x4d,
      0x34,
      0x41,
      0x20,
    ]);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('redacts credentials and local paths from diagnostic errors', () {
    final details = safeAudioErrorDetails(
      FileSystemException(
        'Upload failed token=private-token',
        r'C:\Users\private\voice.m4a',
      ),
    );

    expect(details, contains('token=[redacted]'));
    expect(details, isNot(contains('private-token')));
    expect(details, isNot(contains(r'C:\Users\private')));
  });

  test('accepts Cloudinary MP4 container metadata for an M4A audio upload', () async {
    final uploadedUrl =
        'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/v1/taskmate/voice.mp4';
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'resource_type': 'video',
          'format': 'mp4',
          'bytes': 12,
          'secure_url': uploadedUrl,
        }),
        200,
      );
    });
    final delivery = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-mp4-container',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio:
          ({
            required conversationId,
            required messageId,
            required audioUrl,
            required durationSeconds,
          }) async {
            expect(audioUrl, uploadedUrl);
          },
    );

    await delivery.send();
    client.close();

    expect(delivery.uploadedUrl, uploadedUrl);
    expect(delivery.isSent, isTrue);
  });

  test('accepts video URL as resource type evidence when field is omitted', () async {
    final uploadedUrl =
        'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/v1/taskmate/voice.m4a';
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({'format': 'm4a', 'secure_url': uploadedUrl}),
        200,
      );
    });
    final delivery = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-no-resource-type',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio: ({
        required conversationId,
        required messageId,
        required audioUrl,
        required durationSeconds,
      }) async {},
    );

    await delivery.send();
    client.close();

    expect(delivery.isSent, isTrue);
  });

  test('retries Firestore with the uploaded URL without uploading again', () async {
    var uploadCount = 0;
    final uploadedUrl =
        'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/voice.m4a';
    final client = MockClient((_) async {
      uploadCount++;
      return http.Response(
        jsonEncode({
          'resource_type': 'video',
          'format': 'm4a',
          'bytes': 12,
          'secure_url': uploadedUrl,
        }),
        200,
      );
    });
    final saves = <({String conversationId, String messageId, String url})>[];
    var failFirstWrite = true;
    final delivery = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-123',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio:
          ({
            required conversationId,
            required messageId,
            required audioUrl,
            required durationSeconds,
          }) async {
            saves.add((
              conversationId: conversationId,
              messageId: messageId,
              url: audioUrl,
            ));
            if (failFirstWrite) {
              failFirstWrite = false;
              throw FirebaseException(
                plugin: 'cloud_firestore',
                code: 'permission-denied',
                message: 'User is not a conversation member.',
              );
            }
          },
    );

    await expectLater(
      delivery.send(),
      throwsA(
        isA<FirebaseException>().having(
          (error) => error.code,
          'code',
          'permission-denied',
        ),
      ),
    );
    expect(delivery.uploadedUrl, uploadedUrl);
    expect(delivery.failureStage, 'Firestore write');

    await delivery.send();
    await delivery.send();
    client.close();

    expect(uploadCount, 1);
    expect(saves, hasLength(2));
    expect(
      saves.map((save) => save.conversationId),
      everyElement('direct_alice_bob'),
    );
    expect(saves.map((save) => save.messageId), everyElement('audio-123'));
    expect(saves.map((save) => save.url), everyElement(uploadedUrl));
    expect(delivery.failureStage, isNull);
    expect(delivery.isSent, isTrue);
  });

  test('keeps the saved recording after an upload rejection and retries before Firestore', () async {
    const rejection = 'Upload preset is not allowed for unsigned uploads.';
    final events = <String>[];
    final requestedFilenames = <String?>[];
    final uploadedUrl =
        'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/voice.m4a';
    var uploadCount = 0;
    var saveCount = 0;
    String? savedUrl;
    final client = MockClient((request) async {
      uploadCount++;
      events.add('upload');
      expect(
        request.url.path,
        '/v1_1/${CloudinaryService.cloudName}/video/upload',
      );
      final body = latin1.decode(request.bodyBytes);
      requestedFilenames.add(
        RegExp(r'filename="([^"]+)"').firstMatch(body)?.group(1),
      );
      if (uploadCount == 1) {
        return http.Response(
          jsonEncode({
            'error': {'message': rejection},
          }),
          400,
        );
      }
      return http.Response(
        jsonEncode({
          'resource_type': 'video',
          'format': 'm4a',
          'secure_url': uploadedUrl,
        }),
        200,
      );
    });
    final delivery = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-retry',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio:
          ({
            required conversationId,
            required messageId,
            required audioUrl,
            required durationSeconds,
          }) async {
            events.add('firestore');
            saveCount++;
            savedUrl = audioUrl;
          },
    );

    await expectLater(
      delivery.send(),
      throwsA(
        isA<CloudinaryUploadException>()
            .having((error) => error.statusCode, 'statusCode', 400)
            .having((error) => error.message, 'message', rejection),
      ),
    );
    expect(await audioFile.exists(), isTrue);
    expect(delivery.uploadedUrl, isNull);
    expect(delivery.failureStage, 'upload');
    expect(saveCount, 0);
    expect(events, ['upload']);

    await delivery.send();
    await delivery.send();
    client.close();

    expect(await audioFile.exists(), isTrue);
    expect(requestedFilenames, ['voice.m4a', 'voice.m4a']);
    expect(events, ['upload', 'upload', 'firestore']);
    expect(uploadCount, 2);
    expect(saveCount, 1);
    expect(savedUrl, uploadedUrl);
    expect(delivery.isSent, isTrue);
  });

  test(
    'reports URL validation failures without writing to Firestore',
    () async {
      var saveCount = 0;
      final delivery = AudioMessageDelivery(
        conversationId: 'direct_alice_bob',
        messageId: 'audio-invalid-url',
        senderId: 'alice',
        file: XFile(audioFile.path),
        durationSeconds: 8,
        cloudinary: _StaticCloudinaryService('http://example.com/audio.m4a'),
        saveAudio:
            ({
              required conversationId,
              required messageId,
              required audioUrl,
              required durationSeconds,
            }) async {
              saveCount++;
            },
      );

      await expectLater(delivery.send(), throwsA(isA<FormatException>()));

      expect(delivery.failureStage, 'URL validation');
      expect(saveCount, 0);
    },
  );

  test('resumes at Firestore after an upload-complete UI callback fails', () async {
    var uploadCount = 0;
    var saveCount = 0;
    final uploadedUrl =
        'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/voice.m4a';
    final client = MockClient((_) async {
      uploadCount++;
      return http.Response(
        jsonEncode({
          'resource_type': 'video',
          'format': 'm4a',
          'secure_url': uploadedUrl,
        }),
        200,
      );
    });
    final delivery = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-ui-retry',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio:
          ({
            required conversationId,
            required messageId,
            required audioUrl,
            required durationSeconds,
          }) async {
            saveCount++;
          },
    );

    await expectLater(
      delivery.send(
        onUploadComplete: () => throw StateError('UI callback failed'),
      ),
      throwsA(isA<StateError>()),
    );
    expect(delivery.uploadedUrl, uploadedUrl);
    expect(delivery.failureStage, 'UI state update');
    expect(saveCount, 0);

    await delivery.send();
    client.close();

    expect(uploadCount, 1);
    expect(saveCount, 1);
    expect(delivery.isSent, isTrue);
  });

  test('missing saved files fail during local file validation', () async {
    var uploadCount = 0;
    await audioFile.delete();
    final client = MockClient((_) async {
      uploadCount++;
      return http.Response('{}', 200);
    });
    final delivery = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-missing-file',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio: ({
        required conversationId,
        required messageId,
        required audioUrl,
        required durationSeconds,
      }) async {},
    );

    await expectLater(delivery.send(), throwsA(isA<FileSystemException>()));

    expect(delivery.failureStage, 'local file validation');
    expect(uploadCount, 0);
    client.close();
  });

  test('validates conversation and sender before uploading', () async {
    var uploadCount = 0;
    final client = MockClient((_) async {
      uploadCount++;
      return http.Response('{}', 200);
    });

    final missingConversation = AudioMessageDelivery(
      conversationId: '',
      messageId: 'audio-123',
      senderId: 'alice',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio: ({
        required conversationId,
        required messageId,
        required audioUrl,
        required durationSeconds,
      }) async {},
    );
    await expectLater(missingConversation.send(), throwsA(isA<StateError>()));

    final missingSender = AudioMessageDelivery(
      conversationId: 'direct_alice_bob',
      messageId: 'audio-124',
      senderId: '',
      file: XFile(audioFile.path),
      durationSeconds: 8,
      cloudinary: CloudinaryService(client: client),
      saveAudio: ({
        required conversationId,
        required messageId,
        required audioUrl,
        required durationSeconds,
      }) async {},
    );
    await expectLater(missingSender.send(), throwsA(isA<StateError>()));
    client.close();

    expect(uploadCount, 0);
  });
}

class _StaticCloudinaryService extends CloudinaryService {
  _StaticCloudinaryService(this.url);

  final String url;

  @override
  Future<String> uploadAudio({
    required XFile file,
    required Duration duration,
    void Function(double progress)? onProgress,
  }) async => url;
}
