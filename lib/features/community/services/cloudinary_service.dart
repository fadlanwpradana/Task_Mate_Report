import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'post_image_service.dart';
import 'post_video_service.dart';

class CloudinaryService {
  CloudinaryService({http.Client? client}) : _client = client ?? _sharedClient;

  static const cloudName = 'mr5ddhj5';
  static const uploadPreset = 'taskmate_upload';
  static const folder = 'taskmate';
  static final http.Client _sharedClient = http.Client();

  final http.Client _client;

  Future<List<String>> uploadImages({
    required List<SelectedPostImage> images,
    void Function(double progress)? onProgress,
  }) async {
    PostImageService.ensureCapacity(0, images.length);
    final urls = <String>[];
    final endpoint = Uri.https(
      'api.cloudinary.com',
      '/v1_1/$cloudName/image/upload',
    );

    for (var index = 0; index < images.length; index++) {
      final request = http.MultipartRequest('POST', endpoint)
        ..fields['upload_preset'] = uploadPreset
        ..fields['folder'] = folder
        ..files.add(
          http.MultipartFile.fromBytes(
            'file',
            images[index].bytes,
            filename: 'image-${index + 1}.jpg',
          ),
        );
      final streamedResponse = await _client.send(request);
      final response = await http.Response.fromStream(streamedResponse);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = response.body.isEmpty
            ? response.reasonPhrase ?? 'No error details were returned.'
            : response.body;
        throw CloudinaryUploadException(response.statusCode, message);
      }

      urls.add(_secureUrlFromResponse(response.body, mediaName: 'image'));
      onProgress?.call((index + 1) / images.length);
    }

    return urls;
  }

  Future<String> uploadVideo({
    required XFile file,
    required Duration duration,
    required int expectedSizeBytes,
    void Function(double progress)? onProgress,
  }) async {
    final sizeBytes = await PostVideoService.validateFile(
      file,
      duration: duration,
    );
    if (sizeBytes != expectedSizeBytes) {
      throw const FormatException('The selected video file changed.');
    }

    var sentBytes = 0;
    final endpoint = Uri.https(
      'api.cloudinary.com',
      '/v1_1/$cloudName/video/upload',
    );
    final request = http.MultipartRequest('POST', endpoint)
      ..fields['upload_preset'] = uploadPreset
      ..fields['folder'] = folder
      ..files.add(
        http.MultipartFile(
          'file',
          file.openRead().map((chunk) {
            sentBytes += chunk.length;
            onProgress?.call(sentBytes / sizeBytes);
            return chunk;
          }),
          sizeBytes,
          filename: file.name,
        ),
      );
    onProgress?.call(0);
    final streamedResponse = await _client.send(request);
    final response = await http.Response.fromStream(streamedResponse);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = response.body.isEmpty
          ? response.reasonPhrase ?? 'No error details were returned.'
          : response.body;
      throw CloudinaryUploadException(response.statusCode, message);
    }

    onProgress?.call(1);
    return _secureUrlFromResponse(response.body, mediaName: 'video');
  }

  Future<String> uploadAudio({
    required XFile file,
    required Duration duration,
    void Function(double progress)? onProgress,
  }) async {
    if (duration <= Duration.zero || duration > const Duration(seconds: 60)) {
      throw const FormatException(
        'Audio duration must be between 1 and 60 seconds.',
      );
    }
    if (!file.path.toLowerCase().endsWith('.m4a')) {
      throw const InvalidAudioFileException(
        'Only M4A audio recordings are supported.',
      );
    }
    final sizeBytes = await file.length();
    if (sizeBytes == 0) {
      throw const InvalidAudioFileException('The audio recording is empty.');
    }
    final header = <int>[];
    await for (final chunk in file.openRead(0, 12)) {
      header.addAll(chunk);
      if (header.length >= 12) break;
    }
    if (header.length < 12 ||
        String.fromCharCodes(header.sublist(4, 8)) != 'ftyp') {
      throw const InvalidAudioFileException(
        'The audio recording is not a valid M4A.',
      );
    }

    const uploadResourceType = 'video';
    const mimeType = 'audio/mp4';
    final extension = file.name.split('.').last.toLowerCase();
    var sentBytes = 0;
    final endpoint = Uri.https(
      'api.cloudinary.com',
      '/v1_1/$cloudName/$uploadResourceType/upload',
    );
    final request = http.MultipartRequest('POST', endpoint)
      ..fields['upload_preset'] = uploadPreset
      ..fields['folder'] = folder
      ..files.add(
        http.MultipartFile(
          'file',
          file.openRead().map((chunk) {
            sentBytes += chunk.length;
            onProgress?.call(sentBytes / sizeBytes);
            return chunk;
          }),
          sizeBytes,
          filename: file.name,
          contentType: http.MediaType('audio', 'mp4'),
        ),
      );
    debugPrint(
      'Cloudinary audio upload started: resource_type=$uploadResourceType '
      'extension=$extension mime_type=$mimeType',
    );
    onProgress?.call(0);
    final streamedResponse = await _client.send(request);
    final response = await http.Response.fromStream(streamedResponse);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = _safeCloudinaryError(response.body);
      debugPrint(
        'Cloudinary audio upload rejected: status=${response.statusCode} '
        'resource_type=$uploadResourceType extension=$extension '
        'mime_type=$mimeType response_error="$message" '
        'secure_url_returned=false',
      );
      throw CloudinaryUploadException(response.statusCode, message);
    }

    final data = _decodeResponse(response.body, mediaName: 'audio');
    final rawSecureUrl = data['secure_url'];
    final hasSecureUrl =
        rawSecureUrl is String && rawSecureUrl.trim().isNotEmpty;
    final resourceType = data['resource_type'];
    final format = data['format'];
    final responseBytes = data['bytes'];
    final audioMetadata = data['audio'];
    final audioCodec = audioMetadata is Map ? audioMetadata['codec'] : null;
    debugPrint(
      'Cloudinary audio upload response: status=${response.statusCode} '
      'resource_type=${resourceType ?? 'missing'} format=${format ?? 'missing'} '
      'bytes=${responseBytes ?? 'missing'} '
      'audio_codec=${audioCodec ?? 'missing'} extension=$extension '
      'mime_type=$mimeType response_error=none '
      'secure_url_returned=$hasSecureUrl',
    );
    // Cloudinary's `format` describes the container and can be `mp4` for an
    // M4A/MP4 audio container. The local file was checked for an ISO BMFF
    // `ftyp` signature and uploaded with an audio/mp4 content type. Require
    // Cloudinary's video asset identity when supplied, and corroborate it with
    // the secure delivery URL instead of requiring a single format spelling.
    final secureUri = rawSecureUrl is String
        ? Uri.tryParse(rawSecureUrl)
        : null;
    final cloudinaryVideoUrl =
        secureUri != null &&
        secureUri.scheme == 'https' &&
        secureUri.host == 'res.cloudinary.com' &&
        secureUri.path.startsWith('/$cloudName/video/upload/');
    final validResourceType = resourceType == null || resourceType == 'video';
    final validAudioContainer =
        format is String &&
        const {'m4a', 'aac', 'mp4'}.contains(format.toLowerCase());
    if (!validResourceType || !validAudioContainer || !cloudinaryVideoUrl) {
      throw const FormatException(
        'Cloudinary did not confirm an M4A/AAC audio resource.',
      );
    }

    onProgress?.call(1);
    return _validatedSecureUrl(rawSecureUrl, mediaName: 'audio');
  }

  String _secureUrlFromResponse(String body, {required String mediaName}) {
    final decoded = _decodeResponse(body, mediaName: mediaName);
    return _validatedSecureUrl(decoded['secure_url'], mediaName: mediaName);
  }

  Map<String, dynamic> _decodeResponse(
    String body, {
    required String mediaName,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (error) {
      throw FormatException(
        'Cloudinary returned invalid $mediaName JSON: ${error.message}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Cloudinary returned an invalid upload response.',
      );
    }
    return decoded;
  }

  String _validatedSecureUrl(Object? secureUrl, {required String mediaName}) {
    if (secureUrl is! String) {
      throw FormatException(
        'Cloudinary did not return a valid secure $mediaName URL.',
      );
    }
    final secureUri = Uri.tryParse(secureUrl);
    if (secureUrl.trim().isEmpty ||
        secureUri == null ||
        secureUri.scheme != 'https' ||
        secureUri.host.isEmpty) {
      throw FormatException(
        'Cloudinary did not return a valid secure $mediaName URL.',
      );
    }
    return secureUrl;
  }

  String _safeCloudinaryError(String body) {
    String message;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error'];
        if (error is Map && error['message'] is String) {
          message = error['message'] as String;
        } else {
          message = body;
        }
      } else {
        message = body;
      }
    } on FormatException {
      message = body;
    }
    if (message.isEmpty) return 'No error details were returned.';

    final safeMessage = message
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
        );
    return safeMessage.length <= 500
        ? safeMessage
        : '${safeMessage.substring(0, 500)} [truncated]';
  }
}

class CloudinaryUploadException implements Exception {
  const CloudinaryUploadException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'Cloudinary upload failed ($statusCode): $message';
}

class InvalidAudioFileException extends FormatException {
  const InvalidAudioFileException(super.message);
}
