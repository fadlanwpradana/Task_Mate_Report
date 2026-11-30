import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:task_mate_v4/features/community/services/cloudinary_service.dart';

void main() {
  late Directory directory;
  late File audioFile;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('taskmate-audio-test-');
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

  test('uploads M4A to Cloudinary and returns the secure URL', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1_1/${CloudinaryService.cloudName}/video/upload',
      );
      final body = latin1.decode(request.bodyBytes);
      expect(body.toLowerCase(), contains('content-type: audio/mp4'));
      expect(body, contains('filename="voice.m4a"'));
      expect(body, contains('name="upload_preset"'));
      expect(body, contains('upload_preset'));
      expect(body, contains(CloudinaryService.uploadPreset));
      expect(body, contains('folder'));
      expect(body, contains(CloudinaryService.folder));
      expect(body, contains('voice.m4a'));
      expect(body, isNot(contains('name="api_key"')));
      expect(body, isNot(contains('name="signature"')));
      return http.Response(
        jsonEncode({
          'resource_type': 'video',
          'format': 'm4a',
          'bytes': 12,
          'secure_url':
              'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/voice.m4a',
        }),
        200,
      );
    });
    final progress = <double>[];

    final url = await CloudinaryService(client: client).uploadAudio(
      file: XFile(audioFile.path),
      duration: const Duration(seconds: 60),
      onProgress: progress.add,
    );
    client.close();

    expect(
      url,
      'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/voice.m4a',
    );
    expect(progress.first, 0);
    expect(progress.last, 1);
  });

  test('reports the exact Cloudinary unsigned-preset rejection', () async {
    const message =
        'Upload preset "taskmate_upload" is not allowed for unsigned uploads.';
    final client = MockClient((request) async {
      expect(request.url.path, contains('/video/upload'));
      final body = latin1.decode(request.bodyBytes);
      expect(body, contains(CloudinaryService.uploadPreset));
      return http.Response(
        jsonEncode({
          'error': {'message': message},
        }),
        400,
      );
    });

    await expectLater(
      CloudinaryService(client: client).uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 5),
      ),
      throwsA(
        isA<CloudinaryUploadException>()
            .having((error) => error.statusCode, 'statusCode', 400)
            .having((error) => error.message, 'message', message),
      ),
    );
    client.close();
  });

  test('redacts credentials from Cloudinary error details', () async {
    const secret = 'private-signature-value';
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'error': {
            'message': 'Invalid upload signature=$secret token=private-token',
          },
        }),
        400,
      ),
    );

    await expectLater(
      CloudinaryService(client: client).uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 5),
      ),
      throwsA(
        isA<CloudinaryUploadException>()
            .having(
              (error) => error.message,
              'message',
              contains('Invalid upload'),
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains(secret)),
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('private-token')),
            ),
      ),
    );
    client.close();
  });

  test('rejects empty recordings and durations beyond one minute', () async {
    await audioFile.writeAsBytes([]);
    await expectLater(
      CloudinaryService().uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 2),
      ),
      throwsA(isA<FormatException>()),
    );
    await audioFile.writeAsBytes([1]);
    await expectLater(
      CloudinaryService().uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 61),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects a non-M4A container before uploading', () async {
    await audioFile.writeAsBytes(List<int>.filled(12, 0));

    await expectLater(
      CloudinaryService().uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 5),
      ),
      throwsA(isA<InvalidAudioFileException>()),
    );
  });

  test('rejects a Cloudinary response that does not confirm audio format', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'resource_type': 'video',
          'format': 'mp4',
          'secure_url':
              'https://res.cloudinary.com/${CloudinaryService.cloudName}/video/upload/voice.mp4',
        }),
        200,
      ),
    );

    await expectLater(
      CloudinaryService(client: client).uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 5),
      ),
      throwsA(isA<FormatException>()),
    );
    client.close();
  });

  test('rejects a Cloudinary response with the wrong resource type', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'resource_type': 'image',
          'format': 'm4a',
          'secure_url':
              'https://res.cloudinary.com/${CloudinaryService.cloudName}/image/upload/voice.m4a',
        }),
        200,
      ),
    );

    await expectLater(
      CloudinaryService(client: client).uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 5),
      ),
      throwsA(isA<FormatException>()),
    );
    client.close();
  });

  test('surfaces network failures so the recording can be retried', () async {
    final client = MockClient((_) async {
      throw const SocketException('No network');
    });

    await expectLater(
      CloudinaryService(client: client).uploadAudio(
        file: XFile(audioFile.path),
        duration: const Duration(seconds: 5),
      ),
      throwsA(isA<SocketException>()),
    );
    client.close();
  });
}
