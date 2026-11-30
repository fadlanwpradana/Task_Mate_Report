import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../../community/services/cloudinary_service.dart';

typedef AudioMessageSave = Future<void> Function({
  required String conversationId,
  required String messageId,
  required String audioUrl,
  required int durationSeconds,
});

String safeAudioErrorDetails(Object error) {
  final message = error
      .toString()
      .replaceAll(
        RegExp(r'\bBearer\s+\S+', caseSensitive: false),
        'Bearer [redacted]',
      )
      .replaceAllMapped(
        RegExp(
          r'\b(api[_-]?key|api[_-]?secret|signature|token|authorization)\b\s*([=:])\s*[^\s,;&]+',
          caseSensitive: false,
        ),
        (match) => '${match[1]}${match[2]}[redacted]',
      )
      .replaceAll(
        RegExp(r'https?://\S+\?[^\s]+', caseSensitive: false),
        '[URL redacted]',
      )
      .replaceAll(
        RegExp(r"\bpath\s*=\s*'[^']*'", caseSensitive: false),
        'path=[redacted]',
      )
      .replaceAll(RegExp(r'\b[A-Za-z]:\\[^\s,;)]*'), '[local path]')
      .replaceAll(
        RegExp(r'\bconversations/\S+', caseSensitive: false),
        'conversations/[redacted]',
      )
      .replaceAll(
        RegExp(
          r'\b(message|conversation|sender)Id\s*[:=]\s*[\w-]+',
          caseSensitive: false,
        ),
        'identifier=[redacted]',
      );
  return message.length <= 500
      ? message
      : '${message.substring(0, 500)} [truncated]';
}

class AudioMessageDelivery {
  AudioMessageDelivery({
    required this.conversationId,
    required this.messageId,
    required this.senderId,
    required this.file,
    required this.durationSeconds,
    required this.saveAudio,
    CloudinaryService? cloudinary,
  }) : _cloudinary = cloudinary ?? CloudinaryService();

  final String conversationId;
  final String messageId;
  final String senderId;
  final XFile file;
  final int durationSeconds;
  final AudioMessageSave saveAudio;
  final CloudinaryService _cloudinary;

  String? _uploadedUrl;
  String? _failureStage;
  var _sending = false;
  var _sent = false;

  String? get uploadedUrl => _uploadedUrl;
  String? get failureStage => _failureStage;
  bool get isSent => _sent;

  Future<void> send({
    void Function(double progress)? onUploadProgress,
    VoidCallback? onUploadComplete,
  }) async {
    if (_sent) return;
    if (_sending) throw StateError('This audio message is already sending.');
    _sending = true;
    _failureStage = null;
    var stage = 'validating chat and sender';
    try {
      if (conversationId.trim().isEmpty) {
        throw StateError('Conversation id is missing.');
      }
      if (messageId.trim().isEmpty) {
        throw StateError('Audio message id is missing.');
      }
      if (senderId.trim().isEmpty) {
        throw StateError('A signed-in sender is required.');
      }
      if (durationSeconds < 1 || durationSeconds > 60) {
        throw const FormatException('Invalid audio message duration.');
      }

      var url = _uploadedUrl;
      if (url == null) {
        stage = 'local file validation';
        final extension = file.name.split('.').last.toLowerCase();
        final mimeType = extension == 'm4a' ? 'audio/mp4' : 'unknown';
        final int size;
        try {
          size = await file.length();
        } catch (_) {
          debugPrint(
            'Voice file diagnostics: exists=unknown size=unavailable '
            'extension=.$extension mime_type=$mimeType',
          );
          rethrow;
        }
        debugPrint(
          'Voice file diagnostics: exists=true size=$size '
          'extension=.$extension mime_type=$mimeType',
        );
        if (size == 0) {
          throw const InvalidAudioFileException(
            'The audio recording is empty.',
          );
        }

        stage = 'upload';
        url = await _cloudinary.uploadAudio(
          file: file,
          duration: Duration(seconds: durationSeconds),
          onProgress: onUploadProgress,
        );
        stage = 'URL validation';
        final uri = Uri.tryParse(url);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host != 'res.cloudinary.com' ||
            !uri.path.startsWith('/${CloudinaryService.cloudName}/')) {
          throw const FormatException(
            'Cloudinary returned an invalid audio URL.',
          );
        }
        _uploadedUrl = url;
        stage = 'UI state update';
        onUploadComplete?.call();
      }

      stage = 'Firestore write';
      await saveAudio(
        conversationId: conversationId,
        messageId: messageId,
        audioUrl: url,
        durationSeconds: durationSeconds,
      );
      _sent = true;
    } on FirebaseException catch (error, stackTrace) {
      _failureStage = stage;
      debugPrint(
        'Voice message failed: stage=$stage Firebase code=${error.code} '
        'message=${safeAudioErrorDetails(error.message ?? 'No message')}',
      );
      if (kDebugMode) debugPrintStack(stackTrace: stackTrace);
      Error.throwWithStackTrace(error, stackTrace);
    } catch (error, stackTrace) {
      _failureStage = stage;
      debugPrint(
        'Voice message failed: stage=$stage errorType=${error.runtimeType}',
      );
      if (kDebugMode) {
        debugPrint('Voice message exception: ${safeAudioErrorDetails(error)}');
        debugPrintStack(stackTrace: stackTrace);
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      _sending = false;
    }
  }
}
