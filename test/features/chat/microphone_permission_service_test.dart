import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:task_mate_v4/features/chat/services/microphone_permission_service.dart';

void main() {
  test(
    'does not request again when microphone permission is granted',
    () async {
      var requestCount = 0;
      final service = MicrophonePermissionService(
        status: () async => PermissionStatus.granted,
        request: () async {
          requestCount++;
          return PermissionStatus.denied;
        },
      );

      expect(await service.requestForRecording(), PermissionStatus.granted);
      expect(requestCount, 0);
    },
  );

  test('requests microphone permission when recording is initiated', () async {
    var requestCount = 0;
    final service = MicrophonePermissionService(
      status: () async => PermissionStatus.denied,
      request: () async {
        requestCount++;
        return PermissionStatus.granted;
      },
    );

    expect(await service.requestForRecording(), PermissionStatus.granted);
    expect(requestCount, 1);
  });

  test(
    'returns denied and permanently denied statuses for UI guidance',
    () async {
      for (final status in [
        PermissionStatus.denied,
        PermissionStatus.permanentlyDenied,
      ]) {
        final service = MicrophonePermissionService(
          status: () async => PermissionStatus.denied,
          request: () async => status,
        );

        expect(await service.requestForRecording(), status);
      }
    },
  );
}
