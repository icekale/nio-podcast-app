import 'dart:async';

import 'package:flutter/services.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// Minimal just_audio platform used to drive a real AudioPlayer in tests.
/// It mirrors the subset of the platform interface the live player and queue
/// loading use, and can simulate load failures and stalled connections.
class FakeJustAudioPlatform extends JustAudioPlatform {
  final players = <String, FakeAudioPlayer>{};
  final loadRequests = <LoadRequest>[];
  bool failLoad = false;
  bool hangLoad = false;
  bool hangPlay = false;

  FakeAudioPlayer get last => players.values.last;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = FakeAudioPlayer(this, request.id)
      ..failLoad = failLoad
      ..hangLoad = hangLoad
      ..hangPlay = hangPlay;
    players[request.id] = player;
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async {
    await players.remove(request.id)?.dispose(DisposeRequest());
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(DisposeAllPlayersRequest request) async {
    for (final player in players.values) {
      await player.dispose(DisposeRequest());
    }
    players.clear();
    return DisposeAllPlayersResponse();
  }
}

class FakeAudioPlayer extends AudioPlayerPlatform {
  FakeAudioPlayer(this.platform, super.id);

  final FakeJustAudioPlatform platform;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final _data = StreamController<PlayerDataMessage>.broadcast();
  final seekRequests = <SeekRequest>[];
  List<UriAudioSourceMessage> sequence = const [];
  int? index;
  Duration position = Duration.zero;
  Duration? duration = const Duration(minutes: 1);
  ProcessingStateMessage state = ProcessingStateMessage.idle;
  LoopModeMessage loopMode = LoopModeMessage.off;
  bool playing = false;
  bool failLoad = false;
  bool hangLoad = false;
  bool hangPlay = false;
  bool pauseOnLoad = false;
  Completer<LoadResponse>? _loadGate;
  int playCalls = 0;
  int pauseCalls = 0;
  bool _disposed = false;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => _data.stream;

  void _emitEvent({int? errorCode}) {
    if (_disposed) return;
    _events.add(PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: Duration.zero,
      duration: duration,
      icyMetadata: null,
      currentIndex: index,
      androidAudioSessionId: null,
      errorCode: errorCode,
      errorMessage: errorCode == null ? null : 'boom',
    ));
  }

  /// Simulates a pause/play from the notification, lockscreen or headphones.
  void emitPlaying(bool value) {
    playing = value;
    if (!_disposed) _data.add(PlayerDataMessage(playing: value));
  }

  /// Simulates the Android background stop: playing=false then native dispose
  /// broadcasts processingState idle.
  void emitIdle() {
    playing = false;
    state = ProcessingStateMessage.idle;
    _emitEvent();
  }

  /// Simulates a notification skip or an auto-advance to another item.
  void emitIndex(int nextIndex, {Duration at = Duration.zero}) {
    index = nextIndex;
    position = at;
    state = ProcessingStateMessage.ready;
    _emitEvent();
  }

  void emitPosition(Duration value) {
    position = value;
    _emitEvent();
  }

  void emitCompleted() {
    state = ProcessingStateMessage.completed;
    position = duration ?? position;
    _emitEvent();
  }

  void emitError(int code) {
    state = ProcessingStateMessage.idle;
    _emitEvent(errorCode: code);
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    platform.loadRequests.add(request);
    if (hangLoad) {
      final gate = _loadGate = Completer<LoadResponse>();
      return gate.future;
    }
    if (failLoad) {
      state = ProcessingStateMessage.idle;
      _emitEvent(errorCode: 1);
      throw PlatformException(code: '1', message: 'load failed');
    }
    final source = request.audioSourceMessage;
    if (source is ConcatenatingAudioSourceMessage) {
      sequence = source.children.whereType<UriAudioSourceMessage>().toList();
    } else if (source is UriAudioSourceMessage) {
      sequence = [source];
    } else {
      sequence = const [];
    }
    index = request.initialIndex ?? 0;
    position = request.initialPosition ?? Duration.zero;
    state = ProcessingStateMessage.ready;
    _emitEvent();
    if (pauseOnLoad && playing) {
      emitPlaying(false);
    }
    return LoadResponse(duration: duration);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    playCalls++;
    if (hangPlay) return PlayResponse();
    playing = true;
    if (!_disposed) _data.add(PlayerDataMessage(playing: true));
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    pauseCalls++;
    if (playing) {
      playing = false;
      if (!_disposed) _data.add(PlayerDataMessage(playing: false));
    }
    _emitEvent();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    seekRequests.add(request);
    index = request.index ?? index;
    position = request.position ?? Duration.zero;
    // Seeking away from the end returns the player to a playable state.
    if (state == ProcessingStateMessage.completed) state = ProcessingStateMessage.ready;
    _emitEvent();
    return SeekResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async => SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async => SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async => SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(SetSkipSilenceRequest request) async => SetSkipSilenceResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    loopMode = request.loopMode;
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(SetShuffleModeRequest request) async => SetShuffleModeResponse();

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(SetShuffleOrderRequest request) async => SetShuffleOrderResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(SetAndroidAudioAttributesRequest request) async =>
      SetAndroidAudioAttributesResponse();

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(ConcatenatingInsertAllRequest request) async {
    final at = request.index.clamp(0, sequence.length);
    sequence = [...sequence]..insertAll(at, request.children.whereType<UriAudioSourceMessage>());
    if (index != null && at <= index!) index = index! + request.children.length;
    _emitEvent();
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(ConcatenatingRemoveRangeRequest request) async {
    final removed = request.endIndex - request.startIndex;
    sequence = [...sequence]..removeRange(request.startIndex, request.endIndex);
    if (index != null) {
      if (index! >= request.endIndex) {
        index = index! - removed;
      } else if (index! >= request.startIndex) {
        index = request.startIndex;
      }
    }
    _emitEvent();
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(ConcatenatingMoveRequest request) async {
    final item = sequence.removeAt(request.currentIndex);
    sequence.insert(request.newIndex, item);
    final current = index;
    if (current != null) {
      if (current == request.currentIndex) {
        index = request.newIndex;
      } else if (current > request.currentIndex && current <= request.newIndex) {
        index = current - 1;
      } else if (current < request.currentIndex && current >= request.newIndex) {
        index = current + 1;
      }
    }
    _emitEvent();
    return ConcatenatingMoveResponse();
  }

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    if (_disposed) return DisposeResponse();
    _disposed = true;
    final gate = _loadGate;
    _loadGate = null;
    if (gate != null && !gate.isCompleted) {
      gate.completeError(PlatformException(code: 'abort', message: 'disposed'));
    }
    await _events.close();
    await _data.close();
    return DisposeResponse();
  }
}
