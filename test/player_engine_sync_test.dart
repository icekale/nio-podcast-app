import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/player.dart';

Episode _episode(int id, {String? audioUrl, String? playbackMode}) => Episode(
      id: id,
      title: '节目$id',
      albumId: 1,
      albumName: '专辑$id',
      albumPic: '',
      host: '主播$id',
      durationMs: 60000,
      onlineTime: 0,
      audioUrl: audioUrl ?? 'https://cdn.example/$id.m4a',
      playbackMode: playbackMode ?? '',
    );

/// Minimal just_audio platform used to drive a real [AudioPlayer] in tests.
/// It mirrors what just_audio_background does on notification controls:
/// pause/play arrive as [PlayerDataMessage]s and skip arrives as a direct seek.
class _FakeJustAudioPlatform extends JustAudioPlatform {
  final players = <String, _FakePlayer>{};
  final loadRequests = <LoadRequest>[];

  _FakePlayer get last => players.values.last;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = _FakePlayer(this, request.id);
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

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(this.platform, super.id);

  final _FakeJustAudioPlatform platform;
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
  bool pauseOnLoad = false;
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
    await _events.close();
    await _data.close();
    return DisposeResponse();
  }
}

class _Harness {
  _Harness() {
    platform = _FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    engine = AudioPlayer();
    player = RadioPlayer(audio: engine);
  }

  late final _FakeJustAudioPlatform platform;
  late final AudioPlayer engine;
  late final RadioPlayer player;

  _FakePlayer get fake => platform.last;

  Future<void> dispose() async {
    player.dispose();
    await engine.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Harness h;

  setUp(() => h = _Harness());
  tearDown(() => h.dispose());

  test('loads the playable queue as one playlist with MediaItem tags', () async {
    await h.player.playQueue([_episode(1), _episode(2, audioUrl: ''), _episode(3)], 0);
    await pumpEventQueue();

    expect(h.platform.loadRequests, hasLength(1));
    final request = h.platform.loadRequests.single;
    expect(request.initialIndex, 0);
    final source = request.audioSourceMessage;
    expect(source, isA<ConcatenatingAudioSourceMessage>());
    final children = (source as ConcatenatingAudioSourceMessage).children;
    // The episode without audio stays in the product queue but not in the engine playlist.
    expect(children, hasLength(2));
    expect(h.player.queue.map((e) => e.id), [1, 2, 3]);

    final items = [for (final child in children) (child as IndexedAudioSourceMessage).tag as MediaItem];
    expect(items.map((item) => item.id), ['1', '3']);
    expect(items.map((item) => item.title), ['节目1', '节目3']);
    expect(items.map((item) => item.album), ['专辑1', '专辑3']);
    expect(items.map((item) => item.artist), ['主播1', '主播3']);
    expect(items.map((item) => item.duration), [const Duration(seconds: 60), const Duration(seconds: 60)]);
    expect([for (final child in children) (child as UriAudioSourceMessage).uri], [
      'https://cdn.example/1.m4a',
      'https://cdn.example/3.m4a',
    ]);
    // Every source carries a MediaItem tag, which just_audio_background requires.
    expect(children.every((child) => child is IndexedAudioSourceMessage && child.tag is MediaItem), isTrue);

    expect(h.engine.sequence, hasLength(2));
    expect(h.engine.currentIndex, 0);
    expect(h.player.current?.id, 1);
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
  });

  test('maps engine index changes to current, index and history', () async {
    final notifications = <int>[];
    h.player.addListener(() => notifications.add(h.player.index));
    await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 0);
    await pumpEventQueue();

    // Notification "next" seeks the native player directly to the next index.
    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.index, 1);
    expect(h.player.current?.id, 2);
    expect(h.player.position.inSeconds, 0);
    expect(h.player.playing, isTrue);
    expect(h.player.history.first.id, 2);
    expect(h.player.history.where((e) => e.id == 2), hasLength(1));
    expect(notifications, isNotEmpty);

    // Auto-advance / next to the last item.
    h.fake.emitIndex(2);
    await pumpEventQueue();
    expect(h.player.index, 2);
    expect(h.player.current?.id, 3);
    expect(h.player.history.first.id, 3);

    // Notification "previous".
    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.index, 1);
    expect(h.player.current?.id, 2);
  });

  test('skips unplayable queue entries when the engine advances', () async {
    await h.player.playQueue([_episode(1), _episode(2, audioUrl: ''), _episode(3)], 0);
    await pumpEventQueue();

    // Engine index 1 is episode 3 because episode 2 has no audio.
    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.index, 2);
    expect(h.player.current?.id, 3);
  });

  test('next is disabled at the end of the queue', () async {
    await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 0);
    await pumpEventQueue();
    expect(h.engine.hasPrevious, isFalse);
    expect(h.engine.hasNext, isTrue);
    expect(h.engine.previousIndex, isNull);
    expect(h.engine.nextIndex, 1);

    h.fake.emitIndex(2);
    await pumpEventQueue();
    expect(h.engine.currentIndex, 2);
    expect(h.engine.hasNext, isFalse);
    expect(h.engine.nextIndex, isNull);
    expect(h.engine.hasPrevious, isTrue);
    expect(h.player.hasNeighbor(1), isFalse);
    expect(h.player.hasNeighbor(-1), isTrue);
    expect(h.fake.loopMode, LoopModeMessage.off);
    // just_audio_background derives hasNext from the loaded sequence (shuffle is
    // off, so it uses the item order) and the current index; all three items
    // are loaded, so the last index is the end of the queue.
    final loaded = h.platform.loadRequests.single.audioSourceMessage as ConcatenatingAudioSourceMessage;
    expect(loaded.children, hasLength(3));
    expect([...loaded.shuffleOrder]..sort(), [0, 1, 2]);
  });

  test('external pause and resume from notification keep playing in sync', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    expect(h.player.playing, isTrue);

    var notified = 0;
    h.player.addListener(() => notified++);

    // Notification/lockscreen pause arrives as PlayerDataMessage(playing: false).
    h.fake.emitPlaying(false);
    await pumpEventQueue();
    expect(h.player.playing, isFalse);
    expect(h.engine.playing, isFalse);
    expect(notified, greaterThan(0));
    // Pause keeps the resumable session.
    expect(h.player.current?.id, 1);
    expect(h.player.queue, hasLength(2));

    // Notification play resumes the same session without reloading the queue.
    h.fake.emitPlaying(true);
    await pumpEventQueue();
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
    expect(h.platform.loadRequests, hasLength(1));

    // Audio focus loss pauses the engine directly; focus gain resumes it.
    h.fake.emitPlaying(false);
    await pumpEventQueue();
    expect(h.player.playing, isFalse);
    h.fake.emitPlaying(true);
    await pumpEventQueue();
    expect(h.player.playing, isTrue);
  });

  test('external stop clears the playback session and stays consistent', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    expect(h.player.history.first.id, 1);

    var notified = 0;
    h.player.addListener(() => notified++);

    // Android background stop: playing=false followed by an idle processing state.
    h.fake.emitPlaying(false);
    h.fake.emitIdle();
    await pumpEventQueue();

    expect(notified, greaterThan(0));
    expect(h.player.playing, isFalse);
    expect(h.player.current, isNull);
    expect(h.player.queue, isEmpty);
    expect(h.player.index, -1);
    expect(h.player.position, Duration.zero);
    expect(h.player.history.first.id, 1);

    // Starting something after an external stop loads a fresh engine playlist.
    await h.player.playQueue([_episode(4)], 0);
    await pumpEventQueue();
    expect(h.platform.loadRequests, hasLength(2));
    expect(h.player.current?.id, 4);
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
  });

  test('external stop while paused also clears the session', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isFalse);
    expect(h.player.current?.id, 1);

    h.fake.emitIdle();
    await pumpEventQueue();

    expect(h.player.playing, isFalse);
    expect(h.player.current, isNull);
    expect(h.player.queue, isEmpty);
    expect(h.player.index, -1);
  });

  test('seek forwards to the engine and suppresses stale pre-seek positions', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    h.fake.emitPosition(const Duration(seconds: 30));
    await pumpEventQueue();
    expect(h.player.position.inSeconds, 30);

    await h.player.seek(const Duration(seconds: 10));
    await pumpEventQueue();
    expect(h.fake.seekRequests.last.position, const Duration(seconds: 10));
    expect(h.player.position, const Duration(seconds: 10));

    // The engine can still emit the old position right after seek(); ignore it.
    h.fake.emitPosition(const Duration(seconds: 30));
    await pumpEventQueue();
    expect(h.player.position, const Duration(seconds: 10));
  });

  test('a load error switching to idle is not treated as an external stop', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();

    h.fake.emitError(1);
    await pumpEventQueue();
    expect(h.player.current?.id, 1);
    expect(h.player.queue, hasLength(2));
  });

  test('local toggle pause and resume are not fought by engine echoes', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();

    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isFalse);
    expect(h.engine.playing, isFalse);
    expect(h.fake.pauseCalls, 1);
    expect(h.player.current?.id, 1);

    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
    // Resuming the loaded playlist does not rebuild it.
    expect(h.platform.loadRequests, hasLength(1));
  });

  test('external pause during a queue reload is deferred and wins over play', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();

    h.fake.pauseOnLoad = true;
    await h.player.playQueue([_episode(2), _episode(3)], 0);
    await pumpEventQueue();

    expect(h.platform.loadRequests, hasLength(2));
    expect(h.player.current?.id, 2);
    expect(h.player.playing, isFalse);
    expect(h.engine.playing, isFalse);
    expect(h.player.error, isNull);

    // The session is still loaded, so play resumes without another load.
    h.fake.pauseOnLoad = false;
    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
    expect(h.platform.loadRequests, hasLength(2));
  });

  test('restored session loads the queue at the saved index and position', () async {
    h.player.restore(
      queue: [_episode(1), _episode(2), _episode(3)],
      index: 1,
      history: [_episode(1)],
      position: const Duration(seconds: 20),
      duration: const Duration(seconds: 60),
    );
    expect(h.player.playing, isFalse);
    expect(h.platform.loadRequests, isEmpty);
    expect(h.platform.players, isEmpty);

    await h.player.toggle();
    await pumpEventQueue();
    final request = h.platform.loadRequests.single;
    expect(request.initialIndex, 1);
    expect(request.initialPosition, const Duration(seconds: 20));
    expect(h.engine.currentIndex, 1);
    expect(h.engine.hasPrevious, isTrue);
    expect(h.engine.hasNext, isTrue);
    expect(h.player.playing, isTrue);

    // Notification previous moves to the first item.
    h.fake.emitIndex(0);
    await pumpEventQueue();
    expect(h.player.index, 0);
    expect(h.player.current?.id, 1);
    expect(h.player.position.inSeconds, 0);
    expect(h.player.history.first.id, 1);
  });

  test('playNext and removeFromQueue keep the engine playlist in sync', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();

    await h.player.playNext(_episode(3));
    await pumpEventQueue();
    expect(h.player.queue.map((e) => e.id), [1, 3, 2]);
    expect(h.fake.sequence.map((s) => (s.tag as MediaItem).id), ['1', '3', '2']);
    expect(h.engine.sequence, hasLength(3));

    // Engine index 1 is now episode 3: notification next lands on it.
    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.current?.id, 3);
    expect(h.player.index, 1);

    // Removing a non-current item before the current one shifts both sides.
    h.fake.emitIndex(0);
    await pumpEventQueue();
    await h.player.removeFromQueue(3);
    await pumpEventQueue();
    expect(h.player.queue.map((e) => e.id), [1, 2]);
    expect(h.fake.sequence.map((s) => (s.tag as MediaItem).id), ['1', '2']);
    expect(h.player.current?.id, 1);
    expect(h.engine.currentIndex, 0);
    expect(h.engine.hasNext, isTrue);

    // Removing the current item reloads the playlist at the neighbour.
    await h.player.removeFromQueue(1);
    await pumpEventQueue();
    expect(h.player.queue.map((e) => e.id), [2]);
    expect(h.player.current?.id, 2);
    expect(h.player.index, 0);
    expect(h.player.playing, isTrue);
    expect(h.platform.loadRequests, hasLength(2));
    expect(h.engine.hasNext, isFalse);

    // Removing the last item stops playback and clears the session.
    await h.player.removeFromQueue(2);
    await pumpEventQueue();
    expect(h.player.current, isNull);
    expect(h.player.queue, isEmpty);
    expect(h.player.playing, isFalse);
    expect(h.player.index, -1);
  });

  test('playNext moves an existing queue item after the current episode', () async {
    await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 1);
    await pumpEventQueue();
    expect(h.player.current?.id, 2);
    expect(h.engine.currentIndex, 1);

    // Episode 1 is before the current episode; moving it next must move the engine source too.
    await h.player.playNext(_episode(1));
    await pumpEventQueue();
    expect(h.player.queue.map((e) => e.id), [2, 1, 3]);
    expect(h.player.index, 0);
    expect(h.player.current?.id, 2);
    expect(h.fake.sequence.map((s) => (s.tag as MediaItem).id), ['2', '1', '3']);
    expect(h.engine.currentIndex, 0);
    expect(h.engine.hasPrevious, isFalse);
    expect(h.engine.hasNext, isTrue);
    expect(h.platform.loadRequests, hasLength(1));

    // Notification next now lands on the moved episode.
    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.current?.id, 1);
    expect(h.player.index, 1);
    expect(h.player.history.map((e) => e.id).take(2), [1, 2]);
  });

  test('removing an item before the current keeps the current episode', () async {
    await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 1);
    await pumpEventQueue();
    expect(h.player.current?.id, 2);
    expect(h.engine.currentIndex, 1);
    expect(h.engine.hasPrevious, isTrue);
    expect(h.player.history.map((e) => e.id), [2]);

    await h.player.removeFromQueue(1);
    await pumpEventQueue();

    expect(h.player.queue.map((e) => e.id), [2, 3]);
    expect(h.player.index, 0);
    expect(h.player.current?.id, 2);
    expect(h.fake.sequence.map((s) => (s.tag as MediaItem).id), ['2', '3']);
    expect(h.engine.currentIndex, 0);
    expect(h.engine.hasPrevious, isFalse);
    expect(h.engine.hasNext, isTrue);
    expect(h.player.history.map((e) => e.id), [2]);

    // Notification next still moves to the remaining neighbour.
    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.current?.id, 3);
    expect(h.player.index, 1);
  });

  test('notification skip while paused updates current without starting playback', () async {
    await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 0);
    await pumpEventQueue();
    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isFalse);

    h.fake.emitIndex(1);
    await pumpEventQueue();

    expect(h.player.current?.id, 2);
    expect(h.player.index, 1);
    expect(h.player.playing, isFalse);
    expect(h.engine.playing, isFalse);
    expect(h.player.history.first.id, 2);
  });

  test('playQueue on the current episode replaces the engine playlist', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    h.fake.emitPosition(const Duration(seconds: 10));
    await pumpEventQueue();
    expect(h.player.position.inSeconds, 10);

    // Tapping the playing episode in another list keeps position but swaps the queue.
    await h.player.playQueue([_episode(1), _episode(3)], 0);
    await pumpEventQueue();
    expect(h.platform.loadRequests, hasLength(2));
    final request = h.platform.loadRequests.last;
    expect(request.initialIndex, 0);
    expect(request.initialPosition?.inSeconds, 10);
    expect(h.fake.sequence.map((s) => (s.tag as MediaItem).id), ['1', '3']);
    expect(h.engine.hasNext, isTrue);
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
    expect(h.player.current?.id, 1);

    h.fake.emitIndex(1);
    await pumpEventQueue();
    expect(h.player.current?.id, 3);
    expect(h.player.index, 1);

    // When paused, the new queue is loaded on the next play at the saved position.
    await h.player.toggle();
    await pumpEventQueue();
    h.fake.emitPosition(const Duration(seconds: 20));
    await pumpEventQueue();
    await h.player.playQueue([_episode(3), _episode(4)], 0);
    await pumpEventQueue();
    expect(h.platform.loadRequests, hasLength(3));
    final pausedRequest = h.platform.loadRequests.last;
    expect(pausedRequest.initialIndex, 0);
    expect(pausedRequest.initialPosition?.inSeconds, 20);
    expect(h.player.playing, isTrue);
    expect(h.player.current?.id, 3);
  });

  test('restored stopAfterEpisode arms LoopMode.one when playback starts', () async {
    h.player.restore(
      queue: [_episode(1), _episode(2)],
      index: 0,
      history: const [],
      position: const Duration(seconds: 12),
    );
    h.player.stopAfterEpisode = true;
    expect(h.platform.players, isEmpty);

    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isTrue);
    expect(h.fake.loopMode, LoopModeMessage.one);
  });

  test('stopAfterEpisode pauses when the episode loops back instead of advancing', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    expect(h.fake.loopMode, LoopModeMessage.off);

    h.player.stopAfterEpisode = true;
    await pumpEventQueue();
    expect(h.fake.loopMode, LoopModeMessage.one);

    // Reach the end of the episode; LoopMode.one restarts the same item.
    h.fake.emitPosition(const Duration(seconds: 59));
    await pumpEventQueue();
    h.fake.emitPosition(Duration.zero);
    await pumpEventQueue();

    expect(h.player.playing, isFalse);
    expect(h.player.stopAfterEpisode, isFalse);
    expect(h.player.current?.id, 1);
    expect(h.player.index, 0);
    expect(h.player.position.inSeconds, 0);
    expect(h.fake.pauseCalls, greaterThan(0));
    expect(h.engine.playing, isFalse);
    expect(h.fake.loopMode, LoopModeMessage.off);
  });

  test('loop-one episodes keep looping when stopAfterEpisode is armed', () async {
    await h.player.playQueue([_episode(1, playbackMode: 'loop-one'), _episode(2)], 0);
    await pumpEventQueue();
    expect(h.fake.loopMode, LoopModeMessage.one);

    h.player.stopAfterEpisode = true;
    await pumpEventQueue();
    expect(h.fake.loopMode, LoopModeMessage.one);

    h.fake.emitPosition(const Duration(seconds: 59));
    await pumpEventQueue();
    h.fake.emitPosition(Duration.zero);
    await pumpEventQueue();

    expect(h.player.playing, isTrue);
    expect(h.player.stopAfterEpisode, isTrue);
    expect(h.player.current?.id, 1);
    expect(h.fake.pauseCalls, 0);
  });

  test('completion at the end of the playlist keeps the existing next behaviour', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    h.fake.emitIndex(1);
    await pumpEventQueue();

    // Last item completes: there is no neighbour to advance to.
    h.fake.emitCompleted();
    await pumpEventQueue();
    expect(h.player.current?.id, 2);
    expect(h.player.index, 1);
    expect(h.platform.loadRequests, hasLength(1));
  });
}
