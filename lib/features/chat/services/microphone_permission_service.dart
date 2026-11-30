import 'package:permission_handler/permission_handler.dart';

class MicrophonePermissionService {
  MicrophonePermissionService({
    Future<PermissionStatus> Function()? status,
    Future<PermissionStatus> Function()? request,
  }) : _status = status ?? (() => Permission.microphone.status),
       _request = request ?? Permission.microphone.request;

  final Future<PermissionStatus> Function() _status;
  final Future<PermissionStatus> Function() _request;

  Future<PermissionStatus> requestForRecording() async {
    final current = await _status();
    return current.isGranted ? current : _request();
  }
}
