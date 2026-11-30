import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../../core/app_scope.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/task_date_utils.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/chat_model.dart';
import '../../../shared/widgets/common_widgets.dart';
import '../../community/services/cloudinary_service.dart';
import '../services/audio_message_delivery.dart';
import '../services/chat_audio_player.dart';
import '../services/microphone_permission_service.dart';
import '../services/chat_repository.dart';
import '../widgets/chat_widgets.dart';
import '../widgets/press_and_hold_record_button.dart';

class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen({required this.conversationId, super.key});

  final String conversationId;

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  final _messageController = TextEditingController();
  late final ChatRepository _chat;
  late final ChatAudioPlayer _audioPlayer;

  @override
  void initState() {
    super.initState();
    // Load (and keep listening to) this chat's messages while it's open.
    _chat = AppScope.of(context).chat..openRoom(widget.conversationId);
    _audioPlayer = ChatAudioPlayer();
  }

  @override
  void dispose() {
    _chat.closeRoom(widget.conversationId);
    _messageController.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _messageController.text;
    if (text.trim().isEmpty) return;
    _messageController.clear();
    await AppScope.of(context).chat.send(widget.conversationId, text);
  }

  void _showMembers(Conversation conversation) {
    final l10n = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                '${l10n.groupMembers} (${conversation.memberIds.length + 1})',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: InitialsAvatar(
                name: AppScope.of(context).currentUserName,
              ),
              title: Text(l10n.you),
            ),
            for (final id in conversation.memberIds)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: InitialsAvatar(
                  name: ChatText.name(_chat, conversation, id),
                ),
                title: Text(ChatText.name(_chat, conversation, id)),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final chat = AppScope.of(context).chat;
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) {
        final conversation = chat.byId(widget.conversationId);
        if (conversation == null) return Scaffold(appBar: AppBar());
        if (chat.unreadCount(conversation) > 0) {
          // Messages are visible now; clear the unread badge.
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => chat.markRead(conversation.id),
          );
        }
        final typingId = chat.typingIn(conversation.id);
        final subtitle = typingId != null
            ? (conversation.isGroup
                  ? l10n.userTyping(
                      ChatText.firstName(chat, conversation, typingId),
                    )
                  : l10n.typing)
            : conversation.isGroup
            ? [
                l10n.you,
                for (final id in conversation.memberIds)
                  ChatText.firstName(chat, conversation, id),
              ].join(', ')
            : '';

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: InkWell(
              onTap: conversation.isGroup
                  ? () => _showMembers(conversation)
                  : null,
              child: Row(
                children: [
                  ConversationAvatar(conversation: conversation, radius: 19),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ChatText.title(chat, conversation),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: typingId != null
                                ? AppColors.sageGreen
                                : AppColors.secondaryText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          body: Column(
            children: [
              Expanded(
                child: _MessageList(
                  conversation: conversation,
                  typingId: typingId,
                  audioPlayer: _audioPlayer,
                ),
              ),
              _MessageInput(
                controller: _messageController,
                conversationId: widget.conversationId,
                chat: _chat,
                audioPlayer: _audioPlayer,
                onSend: _send,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.conversation,
    required this.typingId,
    required this.audioPlayer,
  });

  final Conversation conversation;
  final String? typingId;
  final ChatAudioPlayer audioPlayer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final chat = AppScope.of(context).chat;
    final messages = conversation.messages;
    if (messages.isEmpty && typingId == null) {
      return Center(
        child: Text(
          conversation.isGroup
              ? l10n.groupCreatedNote
              : l10n.sayHello(
                  ChatText.firstName(
                    chat,
                    conversation,
                    conversation.memberIds.first,
                  ),
                ),
          style: TextStyle(color: AppColors.secondaryText),
        ),
      );
    }

    // Built oldest-first, then reversed so the list starts at the bottom.
    final items = <Widget>[];
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      final previous = i == 0 ? null : messages[i - 1];
      if (previous == null ||
          !TaskDateUtils.isSameDay(previous.sentAt, message.sentAt)) {
        items.add(_DaySeparator(ChatText.dayLabel(context, message.sentAt)));
      }
      final mine = message.senderId == chat.meId;
      items.add(
        _Bubble(
          message: message,
          mine: mine,
          audioPlayer: audioPlayer,
          senderName:
              conversation.isGroup &&
                  !mine &&
                  previous?.senderId != message.senderId
              ? ChatText.name(chat, conversation, message.senderId)
              : null,
        ),
      );
    }
    if (typingId != null) items.add(const _TypingBubble());

    return ListView(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      children: items.reversed.toList(),
    );
  }
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.border,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, color: AppColors.secondaryText),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.mine,
    required this.audioPlayer,
    required this.senderName,
  });

  final ChatMessage message;
  final bool mine;
  final ChatAudioPlayer audioPlayer;

  /// Shown above the first message of a run in group chats.
  final String? senderName;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textColor = mine ? Colors.white : AppColors.navy;
    final metaColor = mine
        ? Colors.white.withValues(alpha: 0.75)
        : AppColors.secondaryText;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.75,
        ),
        child: Container(
          margin: EdgeInsets.only(top: senderName != null ? 8 : 3, bottom: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          decoration: BoxDecoration(
            color: mine ? AppColors.brand : AppColors.white,
            border: mine ? null : Border.all(color: AppColors.border),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(mine ? 16 : 4),
              bottomRight: Radius.circular(mine ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (senderName != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    senderName!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.skyBlue,
                    ),
                  ),
                ),
              if (message.type == ChatMessageType.audio &&
                  message.audioUrl != null)
                _AudioMessageContent(
                  message: message,
                  mine: mine,
                  audioPlayer: audioPlayer,
                )
              else
                Text(
                  message.text,
                  style: TextStyle(color: textColor, height: 1.35),
                ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    TaskDateUtils.time(context, message.sentAt),
                    style: TextStyle(fontSize: 11, color: metaColor),
                  ),
                  if (mine) ...[
                    const SizedBox(width: 4),
                    Icon(
                      message.isRead
                          ? Icons.done_all_rounded
                          : Icons.done_rounded,
                      size: 15,
                      color: message.isRead
                          ? const Color(0xFF9CC6EC)
                          : metaColor,
                      semanticLabel: message.isRead
                          ? l10n.messageRead
                          : l10n.messageSent,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.white,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '• • •',
          style: TextStyle(
            color: AppColors.secondaryText,
            fontWeight: FontWeight.w800,
            letterSpacing: 2,
          ),
        ),
      ),
    );
  }
}

class _AudioMessageContent extends StatelessWidget {
  const _AudioMessageContent({
    required this.message,
    required this.mine,
    required this.audioPlayer,
  });

  final ChatMessage message;
  final bool mine;
  final ChatAudioPlayer audioPlayer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: audioPlayer,
      builder: (context, _) {
        final active = audioPlayer.messageId == message.id;
        final duration = active && audioPlayer.duration != null
            ? audioPlayer.duration!
            : Duration(seconds: message.audioDurationSeconds ?? 0);
        final progress = active && duration > Duration.zero
            ? (audioPlayer.position.inMilliseconds / duration.inMilliseconds)
                  .clamp(0.0, 1.0)
            : 0.0;
        return SizedBox(
          width: 220,
          child: Row(
            children: [
              IconButton(
                tooltip: audioPlayer.hasError && active
                    ? l10n.audioPlaybackFailed
                    : l10n.voiceMessage,
                onPressed: () => audioPlayer.toggle(
                  messageId: message.id,
                  url: message.audioUrl!,
                  durationSeconds: message.audioDurationSeconds,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                icon: audioPlayer.isLoading && active
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: mine ? Colors.white : AppColors.brand,
                        ),
                      )
                    : Icon(
                        audioPlayer.hasError && active
                            ? Icons.error_outline_rounded
                            : active && audioPlayer.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: mine ? Colors.white : AppColors.brand,
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (audioPlayer.hasError && active)
                      Text(
                        l10n.audioPlaybackFailed,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mine ? Colors.white : AppColors.navy,
                          fontSize: 11,
                        ),
                      )
                    else
                      LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                        backgroundColor: mine
                            ? Colors.white.withValues(alpha: 0.35)
                            : AppColors.border,
                        color: mine ? Colors.white : AppColors.brand,
                      ),
                    const SizedBox(height: 5),
                    Text(
                      _durationLabel(
                        active && audioPlayer.isPlaying
                            ? audioPlayer.position
                            : duration,
                      ),
                      style: TextStyle(
                        color: mine
                            ? Colors.white.withValues(alpha: 0.8)
                            : AppColors.secondaryText,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MessageInput extends StatefulWidget {
  const _MessageInput({
    required this.controller,
    required this.conversationId,
    required this.chat,
    required this.audioPlayer,
    required this.onSend,
  });

  final TextEditingController controller;
  final String conversationId;
  final ChatRepository chat;
  final ChatAudioPlayer audioPlayer;
  final VoidCallback onSend;

  @override
  State<_MessageInput> createState() => _MessageInputState();
}

class _MessageInputState extends State<_MessageInput> {
  static const _maxRecordingDuration = Duration(seconds: 60);
  final _recorder = AudioRecorder();
  final _microphonePermission = MicrophonePermissionService();
  Timer? _recordingTimer;
  Timer? _maxRecordingTimer;
  StreamSubscription<Amplitude>? _amplitudeSubscription;
  File? _draftFile;
  File? _recordingFile;
  String? _draftMessageId;
  AudioMessageDelivery? _delivery;
  DateTime? _recordingStartedAt;
  Duration _recordingDuration = Duration.zero;
  double _amplitude = -60;
  double _uploadProgress = 0;
  bool _isStarting = false;
  bool _isRecording = false;
  bool _releaseRequested = false;
  bool _cancelRequested = false;
  bool _isSending = false;
  bool _isSavingMessage = false;

  @override
  void dispose() {
    _recordingTimer?.cancel();
    _maxRecordingTimer?.cancel();
    unawaited(_amplitudeSubscription?.cancel());
    if (_isRecording) {
      unawaited(_stopAndDisposeRecorder());
    } else {
      unawaited(_disposeRecorder());
    }
    super.dispose();
  }

  Future<void> _stopAndDisposeRecorder() async {
    try {
      final path = await _recorder.stop();
      final file = path == null ? _recordingFile : File(path);
      if (file != null) await _deleteRecording(file);
    } catch (error) {
      debugPrint('Voice recording cleanup failed: $error');
    } finally {
      await _disposeRecorder();
    }
  }

  Future<void> _disposeRecorder() async {
    try {
      await _recorder.dispose();
    } catch (error) {
      debugPrint('Voice recorder cleanup failed: $error');
    }
  }

  Future<void> _startRecording() async {
    if (_isStarting || _isRecording || _draftFile != null || _isSending) return;
    final l10n = AppLocalizations.of(context);
    _isStarting = true;
    _releaseRequested = false;
    _cancelRequested = false;
    setState(() {});
    try {
      final permission = await _microphonePermission.requestForRecording();
      if (!mounted) return;
      if (!permission.isGranted) {
        _showPermissionMessage(permission);
        return;
      }
      if (!await _recorder.hasPermission(request: false)) {
        _showMessage(l10n.microphonePermissionDenied);
        return;
      }

      final directory = await Directory.systemTemp.createTemp(
        'taskmate-voice-',
      );
      final file = File(
        '${directory.path}${Platform.pathSeparator}voice-message.m4a',
      );
      _recordingFile = file;
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: file.path,
      );
      if (!mounted) {
        await _recorder.stop();
        return;
      }
      _recordingStartedAt = DateTime.now();
      _isRecording = true;
      _recordingTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        final startedAt = _recordingStartedAt;
        if (startedAt == null || !mounted) return;
        final elapsed = DateTime.now().difference(startedAt);
        if (elapsed >= _maxRecordingDuration) {
          unawaited(_stopRecording());
        } else {
          setState(() => _recordingDuration = elapsed);
        }
      });
      _maxRecordingTimer = Timer(_maxRecordingDuration, () {
        if (_isRecording) unawaited(_stopRecording());
      });
      _amplitudeSubscription = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 200))
          .listen((amplitude) {
            if (mounted) setState(() => _amplitude = amplitude.current);
          });
      setState(() {});
      if (_cancelRequested) {
        await _stopRecording(discard: true);
      } else if (_releaseRequested) {
        await _stopRecording();
      }
    } catch (error) {
      debugPrint('Voice recording could not start: $error');
      final file = _recordingFile;
      _recordingFile = null;
      if (file != null) await _deleteRecording(file);
      if (mounted) {
        _showMessage(l10n.recordingStartFailed);
      }
    } finally {
      _isStarting = false;
      if (mounted) setState(() {});
    }
  }

  void _showPermissionMessage(PermissionStatus permission) {
    final l10n = AppLocalizations.of(context);
    final permanentlyDenied =
        permission.isPermanentlyDenied || permission.isRestricted;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          permanentlyDenied
              ? l10n.microphonePermissionPermanentlyDenied
              : l10n.microphonePermissionDenied,
        ),
        action: permanentlyDenied
            ? SnackBarAction(
                label: l10n.openSettings,
                onPressed: () => unawaited(openAppSettings()),
              )
            : null,
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _releaseMicrophone() {
    _releaseRequested = true;
    if (_isRecording) unawaited(_stopRecording());
  }

  void _cancelMicrophonePress() {
    _releaseRequested = true;
    _cancelRequested = true;
    if (_isRecording) unawaited(_stopRecording(discard: true));
  }

  Future<void> _stopRecording({bool discard = false}) async {
    if (!_isRecording) return;
    _isRecording = false;
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _maxRecordingTimer?.cancel();
    _maxRecordingTimer = null;
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
    try {
      final path = await _recorder.stop();
      final file = path == null ? _recordingFile : File(path);
      _recordingFile = null;
      final recording = file != null && await file.exists() ? file : null;
      final startedAt = _recordingStartedAt;
      final duration = startedAt == null
          ? Duration.zero
          : DateTime.now().difference(startedAt);
      _recordingStartedAt = null;
      if (discard) {
        if (recording != null) await _deleteRecording(recording);
        if (mounted) setState(() => _recordingDuration = Duration.zero);
        return;
      }
      if (recording == null) {
        if (mounted) {
          _showMessage(AppLocalizations.of(context).recordingSaveFailed);
          setState(() => _recordingDuration = Duration.zero);
        }
        return;
      }
      final fileSize = await recording.length();
      if (fileSize == 0) {
        await _deleteRecording(recording);
        if (mounted) {
          _showMessage(AppLocalizations.of(context).recordingSaveFailed);
          setState(() => _recordingDuration = Duration.zero);
        }
        return;
      }
      debugPrint(
        'Voice recording completed: bytes=$fileSize '
        'durationMs=${duration.inMilliseconds}',
      );
      if (!mounted) {
        await _deleteRecording(recording);
        return;
      }
      setState(() {
        _draftFile = recording;
        _draftMessageId = 'audio-${DateTime.now().microsecondsSinceEpoch}';
        _delivery = null;
        _recordingDuration = duration > _maxRecordingDuration
            ? _maxRecordingDuration
            : duration;
      });
    } catch (error) {
      debugPrint('Voice recording could not finish: $error');
      final file = _recordingFile;
      _recordingFile = null;
      _recordingStartedAt = null;
      if (file != null) await _deleteRecording(file);
      if (mounted) {
        _showMessage(AppLocalizations.of(context).recordingSaveFailed);
        setState(() {});
      }
    }
  }

  Future<void> _discardRecording() async {
    if (_isRecording) {
      await _stopRecording(discard: true);
    }
    final file = _draftFile;
    setState(() {
      _draftFile = null;
      _draftMessageId = null;
      _delivery = null;
      _recordingDuration = Duration.zero;
    });
    if (file != null) await _deleteRecording(file);
  }

  Future<void> _deleteRecording(File file) async {
    try {
      final parent = file.parent;
      if (await parent.exists()) await parent.delete(recursive: true);
    } catch (error) {
      debugPrint('Temporary voice recording cleanup failed: $error');
    }
  }

  Future<void> _sendRecording() async {
    final file = _draftFile;
    final messageId = _draftMessageId;
    if (_isSending || file == null || messageId == null) return;
    final durationSeconds = _recordingDuration.inSeconds.clamp(1, 60).toInt();
    final delivery = _delivery ??= AudioMessageDelivery(
      conversationId: widget.conversationId,
      messageId: messageId,
      senderId: widget.chat.meId,
      file: XFile(file.path),
      durationSeconds: durationSeconds,
      saveAudio: widget.chat.sendAudio,
    );
    setState(() {
      _isSending = true;
      _isSavingMessage = delivery.uploadedUrl != null;
      _uploadProgress = 0;
    });
    var uiFailureStage = 'delivery';
    try {
      await delivery.send(
        onUploadProgress: (progress) {
          if (mounted) setState(() => _uploadProgress = progress);
        },
        onUploadComplete: () {
          if (mounted) setState(() => _isSavingMessage = true);
        },
      );
      uiFailureStage = 'recording cleanup';
      await _deleteRecording(file);
      if (!mounted) return;
      uiFailureStage = 'UI state update';
      setState(() {
        _draftFile = null;
        _draftMessageId = null;
        _delivery = null;
        _recordingDuration = Duration.zero;
      });
    } catch (error, stackTrace) {
      final failureStage = delivery.failureStage ?? uiFailureStage;
      debugPrint(
        'Voice message failed: stage=$failureStage '
        'errorType=${error.runtimeType}',
      );
      if (kDebugMode) {
        debugPrint('Voice message exception: ${safeAudioErrorDetails(error)}');
        debugPrintStack(stackTrace: stackTrace);
      }
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        final message = switch (error) {
          SocketException() ||
          TimeoutException() ||
          http.ClientException() => l10n.audioNetworkFailed,
          CloudinaryUploadException(:final statusCode, :final message) =>
            l10n.audioCloudinaryUploadFailed(statusCode, message),
          InvalidAudioFileException() ||
          FileSystemException() => l10n.audioRecordingInvalid,
          FirebaseException(:final code) => l10n.audioFirestoreSendFailed(code),
          FormatException() => l10n.audioUploadFailed(
            failureStage,
            safeAudioErrorDetails(error),
          ),
          _ => l10n.audioUploadFailed(
            failureStage,
            safeAudioErrorDetails(error),
          ),
        };
        _showMessage(message);
      }
    } finally {
      _isSending = false;
      _isSavingMessage = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      color: AppColors.white,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(child: _composerContent(l10n)),
            const SizedBox(width: 4),
            if (_draftFile != null)
              IconButton.filled(
                tooltip: _delivery?.uploadedUrl != null
                    ? l10n.retry
                    : l10n.sendVoiceMessage,
                onPressed: _isSending ? null : _sendRecording,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.brand,
                  foregroundColor: Colors.white,
                ),
                icon: _isSending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send_rounded, size: 20),
              )
            else
              IconButton.filled(
                tooltip: l10n.send,
                onPressed: _isRecording || _isStarting || _isSending
                    ? null
                    : widget.onSend,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.brand,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.send_rounded, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  Widget _composerContent(AppLocalizations l10n) {
    final Widget content;
    if (_isRecording || _isStarting) {
      content = Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            if (_isRecording)
              const _RecordingDot()
            else
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            const SizedBox(width: 8),
            Text(
              _isRecording
                  ? l10n.recordingVoiceMessage
                  : l10n.recordVoiceMessage,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            if (_isRecording)
              Expanded(child: _RecordingWaveform(amplitude: _amplitude))
            else
              const Spacer(),
            const SizedBox(width: 6),
            Text(_durationLabel(_recordingDuration)),
            IconButton(
              tooltip: l10n.discardRecording,
              onPressed: _isStarting ? null : _discardRecording,
              icon: const Icon(Icons.delete_outline_rounded),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      );
    } else if (_draftFile case final draft?) {
      final activeId = 'draft-$_draftMessageId';
      content = Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: l10n.voiceMessage,
              onPressed: _isSending
                  ? null
                  : () => widget.audioPlayer.toggle(
                      messageId: activeId,
                      url: draft.uri.toString(),
                      durationSeconds: _recordingDuration.inSeconds,
                    ),
              icon: const Icon(Icons.play_arrow_rounded),
            ),
            Expanded(
              child: _isSending
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _isSavingMessage
                              ? l10n.sendingVoiceMessage
                              : l10n.uploadingVoiceMessage(
                                  (_uploadProgress * 100).round(),
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: _isSavingMessage ? null : _uploadProgress,
                        ),
                      ],
                    )
                  : Text(
                      _durationLabel(_recordingDuration),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
            ),
            IconButton(
              tooltip: l10n.discardRecording,
              onPressed: _isSending ? null : _discardRecording,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
      );
    } else {
      content = TextField(
        controller: widget.controller,
        minLines: 1,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: l10n.messageHint,
          fillColor: AppColors.background,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 10,
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(child: content),
        const SizedBox(width: 2),
        PressAndHoldRecordButton(
          label: l10n.recordVoiceMessage,
          isRecording: _isRecording,
          isEnabled: _draftFile == null && !_isSending,
          onStart: _startRecording,
          onRelease: _releaseMicrophone,
          onCancel: _cancelMicrophonePress,
        ),
      ],
    );
  }
}

class _RecordingDot extends StatefulWidget {
  const _RecordingDot();

  @override
  State<_RecordingDot> createState() => _RecordingDotState();
}

class _RecordingDotState extends State<_RecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1).animate(_controller),
      child: const Icon(Icons.circle, size: 12, color: Colors.red),
    );
  }
}

class _RecordingWaveform extends StatelessWidget {
  const _RecordingWaveform({required this.amplitude});

  final double amplitude;

  @override
  Widget build(BuildContext context) {
    final level = ((amplitude + 60) / 60).clamp(0.0, 1.0);
    return SizedBox(
      height: 26,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var index = 0; index < 14; index++)
            Container(
              width: 2,
              height: 4 + (level * (8 + ((index * 7) % 12))),
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: AppColors.brand,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    );
  }
}

String _durationLabel(Duration duration) {
  final seconds = duration.inSeconds.clamp(0, 5999);
  final minutesText = (seconds ~/ 60).toString().padLeft(2, '0');
  final secondsText = (seconds % 60).toString().padLeft(2, '0');
  return '$minutesText:$secondsText';
}
