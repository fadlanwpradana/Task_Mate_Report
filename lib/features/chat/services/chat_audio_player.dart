import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

abstract interface class AudioPlaybackEngine {
  Stream<PlayerState> get playerStateStream;
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;

  Future<void> stop();
  Future<Duration?> setUrl(String url);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> dispose();
}

class JustAudioPlaybackEngine implements AudioPlaybackEngine {
  JustAudioPlaybackEngine() : _player = AudioPlayer();

  final AudioPlayer _player;

  @override
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<Duration?> get durationStream => _player.durationStream;

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<Duration?> setUrl(String url) => _player.setUrl(url);

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> dispose() => _player.dispose();
}

class ChatAudioPlayer extends ChangeNotifier {
  ChatAudioPlayer({AudioPlaybackEngine? engine})
    : _engine = engine ?? JustAudioPlaybackEngine() {
    _positionSubscription = _engine.positionStream.listen((position) {
      _position = position;
      notifyListeners();
    });
    _durationSubscription = _engine.durationStream.listen((duration) {
      _duration = duration;
      notifyListeners();
    });
    _stateSubscription = _engine.playerStateStream.listen(
      (state) {
        _isPlaying = state.playing;
        if (state.processingState == ProcessingState.completed) {
          _isPlaying = false;
          _position = Duration.zero;
          unawaited(_engine.seek(Duration.zero));
        }
        notifyListeners();
      },
      onError: (Object error) {
        _error = true;
        _loading = false;
        notifyListeners();
      },
    );
  }

  final AudioPlaybackEngine _engine;
  late final StreamSubscription<Duration> _positionSubscription;
  late final StreamSubscription<Duration?> _durationSubscription;
  late final StreamSubscription<PlayerState> _stateSubscription;

  String? _messageId;
  Duration _position = Duration.zero;
  Duration? _duration;
  var _isPlaying = false;
  var _loading = false;
  var _error = false;

  String? get messageId => _messageId;
  Duration get position => _position;
  Duration? get duration => _duration;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _loading;
  bool get hasError => _error;

  Future<void> toggle({
    required String messageId,
    required String url,
    int? durationSeconds,
  }) async {
    if (_messageId == messageId && !_error && !_loading) {
      if (_isPlaying) {
        await _engine.pause();
        return;
      }
      if (_duration != null && _position >= _duration!) {
        await _engine.seek(Duration.zero);
      }
      unawaited(_play());
      return;
    }
    if (_messageId == messageId && _loading) return;

    _messageId = messageId;
    _position = Duration.zero;
    _duration = durationSeconds == null
        ? null
        : Duration(seconds: durationSeconds);
    _isPlaying = false;
    _loading = true;
    _error = false;
    notifyListeners();
    try {
      await _engine.stop();
      final duration = await _engine.setUrl(url);
      _duration = duration ?? _duration;
      _loading = false;
      notifyListeners();
      unawaited(_play());
    } catch (error) {
      debugPrint('Audio message could not be loaded: $error');
      _loading = false;
      _isPlaying = false;
      _error = true;
      notifyListeners();
    }
  }

  Future<void> _play() async {
    try {
      await _engine.play();
    } catch (error) {
      debugPrint('Audio message could not be played: $error');
      _loading = false;
      _isPlaying = false;
      _error = true;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    unawaited(_positionSubscription.cancel());
    unawaited(_durationSubscription.cancel());
    unawaited(_stateSubscription.cancel());
    unawaited(_engine.dispose());
    super.dispose();
  }
}
