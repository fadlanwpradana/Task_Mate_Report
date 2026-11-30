import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:task_mate_v4/features/chat/services/chat_audio_player.dart';

void main() {
  test('shares one player, updates progress, and handles completion', () async {
    final engine = _FakeAudioPlaybackEngine();
    final player = ChatAudioPlayer(engine: engine);

    await player.toggle(
      messageId: 'message-1',
      url: 'https://res.cloudinary.com/test/voice.m4a',
      durationSeconds: 8,
    );
    engine.emitState(playing: true);
    engine.positionController.add(const Duration(seconds: 3));
    expect(player.isPlaying, isTrue);
    expect(player.position, const Duration(seconds: 3));

    await player.toggle(
      messageId: 'message-2',
      url: 'https://res.cloudinary.com/test/other.m4a',
      durationSeconds: 5,
    );
    expect(engine.urls, hasLength(2));
    expect(engine.stopCount, 2);

    engine.emitState(
      playing: false,
      processingState: ProcessingState.completed,
    );
    expect(player.isPlaying, isFalse);
    expect(player.position, Duration.zero);
    expect(engine.seekPositions, contains(Duration.zero));
    player.dispose();
  });

  test('playback failures are exposed as a retryable error state', () async {
    final engine = _FakeAudioPlaybackEngine()..failLoading = true;
    final player = ChatAudioPlayer(engine: engine);

    await player.toggle(
      messageId: 'message-1',
      url: 'https://res.cloudinary.com/test/unavailable.m4a',
      durationSeconds: 3,
    );

    expect(player.hasError, isTrue);
    expect(player.isLoading, isFalse);
    player.dispose();
  });
}

class _FakeAudioPlaybackEngine implements AudioPlaybackEngine {
  final stateController = StreamController<PlayerState>.broadcast(sync: true);
  final positionController = StreamController<Duration>.broadcast(sync: true);
  final durationController = StreamController<Duration?>.broadcast(sync: true);
  final urls = <String>[];
  final seekPositions = <Duration>[];
  var stopCount = 0;
  var failLoading = false;

  @override
  Stream<PlayerState> get playerStateStream => stateController.stream;

  @override
  Stream<Duration> get positionStream => positionController.stream;

  @override
  Stream<Duration?> get durationStream => durationController.stream;

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<Duration?> setUrl(String url) async {
    urls.add(url);
    if (failLoading) throw StateError('Playback failed');
    return const Duration(seconds: 8);
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {
    seekPositions.add(position);
  }

  void emitState({
    required bool playing,
    ProcessingState processingState = ProcessingState.ready,
  }) {
    stateController.add(PlayerState(playing, processingState));
  }

  @override
  Future<void> dispose() async {
    await stateController.close();
    await positionController.close();
    await durationController.close();
  }
}
