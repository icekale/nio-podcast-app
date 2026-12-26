import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'api.dart';
import 'library.dart';
import 'custom_albums.dart';

/// Connection state of the live broadcast session.
enum LivePlaybackStatus { idle, connecting, playing, failed }

/// Whether a saved position should be restored: past the opening (>10s) and
/// at least 30s before the end. Unknown durations never resume.
bool canResume(Duration position, Duration duration) =>
    position > const Duration(seconds: 10) &&
    duration > Duration.zero &&
    duration - position >= const Duration(seconds: 30);

/// Snapshot returned by [RadioPlayer.removeFromQueue] so the UI can undo it.
class QueueRemoval {
  const QueueRemoval({
    required this.episode,
    required this.index,
    required this.wasCurrent,
    required this.wasPlaying,
    required this.previousQueue,
    required this.previousIndex,
    required this.previousCurrent,
    required this.previousPosition,
    required this.previousDuration,
    required this.previousHistory,
    required this.previousEnded,
  });

  final Episode episode;
  final int index;
  final bool wasCurrent;
  final bool wasPlaying;
  final List<Episode> previousQueue;
  final int previousIndex;
  final Episode? previousCurrent;
  final Duration previousPosition;
  final Duration previousDuration;
  final List<Episode> previousHistory;
  final bool previousEnded;
}

/// Owns the playback session and keeps it in sync with the just_audio engine.
///
/// The playable queue is loaded into the engine as one playlist so the
/// background notification (just_audio_background) gets previous/next
/// controls, with next disabled at the end of the queue. The engine can also
/// change state on its own (notification/lockscreen/headphone/audio-focus
/// pause or stop, notification skip, auto-advance), so engine events are
/// written back into [playing]/[current]/[index] here.
class RadioPlayer extends ChangeNotifier {
  RadioPlayer({this.audio, this.skipAudio = false, this.liveConnectTimeout = const Duration(seconds: 15)}) {
    if (!skipAudio) {
      addListener(_syncListening);
      _positionSub = engine.positionStream.listen((value) {
        // Live streams have no seekable progress; keep the paused recording position.
        if (_liveEpisode != null) return;
        // The queue-end position is pinned to 100% until the user replays or seeks.
        if (_ended) return;
        // Guard against the engine still streaming pre-seek positions right after seek().
        if (DateTime.now().difference(_lastSeekAt).inMilliseconds < 400) return;
        final now = DateTime.now();
        if (now.difference(_lastPositionAt).inMilliseconds < 1000 && value < position + const Duration(seconds: 2)) {
          position = value;
          return;
        }
        _lastPositionAt = now;
        position = value;
        notifyListeners();
      });
      _durationSub = engine.durationStream.listen((value) {
        if (_liveEpisode != null) return;
        duration = value ?? Duration.zero;
        if (_ended && duration > Duration.zero) position = duration;
        notifyListeners();
      });
      _completeSub = engine.processingStateStream.listen((state) {
        if (state != ProcessingState.completed) return;
        if (_liveEpisode != null) {
          unawaited(stopLive());
          return;
        }
        // loop-one tracks are handled by LoopMode.one; never auto-advance.
        if (isLoopingEpisode(current)) return;
        saveProgress(done: true);
        if (stopAfterEpisode) {
          stopAfterEpisode = false;
          playing = false;
          notifyListeners();
          unawaited(_pauseEngine());
          return;
        }
        // Queue end: stop at 100% and keep the playlist loaded so play replays.
        if (!hasNeighbor(1)) {
          unawaited(_finishQueue());
          return;
        }
        unawaited(next());
      });
      _playingSub = engine.playingStream.listen(_onEnginePlaying);
      _playerStateSub = engine.playerStateStream.listen(_onEnginePlayerState);
      _indexSub = engine.currentIndexStream.listen(_onEngineIndex);
      _discontinuitySub = engine.positionDiscontinuityStream.listen(_onPositionDiscontinuity);
      _errorSub = engine.errorStream.listen(_onEngineError);
    }
  }

  final library = EpisodeLibrary();

  void saveProgress({bool done = false}) {
    if (!done && library.progress(current?.id ?? 0)?.done == true && (_ended || position >= duration)) return;
    library.recordProgress(current, position, duration, done: done || _ended);
  }

  void _restoreProgress(Episode episode) {
    final entry = library.progress(episode.id);
    final resume = entry != null && !entry.done && canResume(entry.position, entry.duration);
    position = resume ? entry.position : Duration.zero;
    duration = resume ? entry.duration : Duration.zero;
  }

  Future<void> setSpeed(double rate) async {
    if (!playbackRates.contains(rate) || isLive || isLoopingEpisode(current)) return;
    if (!skipAudio && _loaded) await engine.setSpeed(rate);
    library.setRate(rate);
    notifyListeners();
  }

  void _syncListening() {
    if (skipAudio) return;
    final audible = engine.playing && engine.processingState == ProcessingState.ready;
    if (audible && !isLive && playing && _loaded && current != null && history.firstOrNull?.id != current!.id) {
      _recordHistory(current!);
    }
    library.listenTo(audible ? (livePlaying ? liveEpisode : !isLive && playing && _loaded ? current : null) : null);
  }

  final AudioPlayer? audio;
  final bool skipAudio;
  final Duration liveConnectTimeout;
  AudioPlayer? _owned;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<ProcessingState>? _completeSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<PositionDiscontinuity>? _discontinuitySub;
  StreamSubscription<PlayerException>? _errorSub;
  DateTime _lastPositionAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _loaded = false;
  // Episode ids loaded into the engine playlist, in play order. Episodes
  // without audio stay in [queue] but are left out of the engine playlist.
  List<int> _engineQueueIds = const [];
  // Echo guard: while RadioPlayer itself is driving the engine, stream events
  // that match the expected playing state are echoes of our own command. A
  // contradicting event (e.g. a notification pause during a load) is deferred
  // and applied once the command settles.
  int _drivingEngine = 0;
  bool _expectedEnginePlaying = false;
  bool? _deferredEnginePlaying;

  Episode? current;
  List<Episode> queue = const [];
  List<Episode> history = const [];
  int index = -1;
  bool playing = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  String? error;
  bool _ended = false;
  bool _stopAfterEpisode = false;

  /// True after the last playable episode finished. The playlist stays loaded
  /// so the next play is a replay from 0:00.
  bool get ended => _ended;

  // Live playback runs on the same engine (just_audio_background only supports
  // one player) while the normal queue/current/position stay paused in memory.
  Episode? _liveEpisode;
  LivePlaybackStatus _liveStatus = LivePlaybackStatus.idle;
  Timer? _liveConnectTimer;
  int _liveAttempt = 0;
  bool _liveStarting = false;

  Episode? get liveEpisode => _liveEpisode;
  LivePlaybackStatus get liveStatus => _liveStatus;
  bool get isLive => _liveEpisode != null;
  bool get liveFailed => _liveEpisode != null && _liveStatus == LivePlaybackStatus.failed;
  bool get livePlaying => _liveEpisode != null && _liveStatus == LivePlaybackStatus.playing;

  /// Stop after the current episode ends (queue sheet sleep timer).
  ///
  /// While armed, the engine runs with [LoopMode.one] so the end of the
  /// episode surfaces as a loop-back discontinuity that we pause on. The
  /// trade-off is that the notification's previous/next controls restart the
  /// current episode instead of skipping while the timer is armed.
  bool get stopAfterEpisode => _stopAfterEpisode;
  set stopAfterEpisode(bool value) {
    if (_stopAfterEpisode == value) return;
    _stopAfterEpisode = value;
    if (!skipAudio && _loaded) _requestLoopModeSync();
  }

  AudioPlayer get engine {
    if (audio != null) return audio!;
    return _owned ??= AudioPlayer();
  }

  void restore({
    required List<Episode> queue,
    required int index,
    required List<Episode> history,
    Duration position = Duration.zero,
    Duration duration = Duration.zero,
  }) {
    this.history = history;
    if (queue.isEmpty || index < 0 || index >= queue.length) return;
    this.queue = List.of(queue);
    this.index = index;
    current = queue[index];
    this.position = position;
    this.duration = duration;
    playing = false;
    _ended = false;
    error = null;
    _loaded = false;
    _engineQueueIds = const [];
    notifyListeners();
  }

  bool hasNeighbor(int direction) {
    for (var cursor = index + direction; cursor >= 0 && cursor < queue.length; cursor += direction) {
      if (queue[cursor].audioUrl.isNotEmpty) return true;
    }
    return false;
  }

  bool atStartOf(List<Episode> episodes) {
    if (isLive || index != 0 || queue.length != episodes.length || episodes.isEmpty) return false;
    for (var i = 0; i < queue.length; i++) {
      if (queue[i].id != episodes[i].id || queue[i].playbackMode != episodes[i].playbackMode) return false;
    }
    return true;
  }

  Future<void> playQueue(List<Episode> nextQueue, int nextIndex, {Duration? startAt}) async {
    if (nextIndex < 0 || nextIndex >= nextQueue.length) return;
    if (nextQueue[nextIndex].isUpcoming) return;
    if (_liveEpisode != null) await _endLive(notify: false);
    final next = nextQueue[nextIndex];
    if (current?.id == next.id && isLoopingEpisode(current) == isLoopingEpisode(next) && startAt == null) {
      final playableIds = [for (final item in nextQueue) if (item.audioUrl.isNotEmpty) item.id];
      final engineOutdated = _loaded && !listEquals(playableIds, _engineQueueIds);
      queue = List.of(nextQueue);
      index = nextIndex;
      if (engineOutdated && !playing) {
        _loaded = false;
        _engineQueueIds = const [];
      }
      notifyListeners();
      if (engineOutdated && playing) {
        // Rebuild the engine playlist so notification next/previous follow the new queue.
        final loaded = await _loadQueueOnEngine(initialPosition: position);
        if (!loaded) {
          error = '音频加载失败，请检查网络后重试';
          playing = false;
          notifyListeners();
        }
        return;
      }
      if (!playing && next.audioUrl.isNotEmpty) {
        playing = true;
        notifyListeners();
        await _play();
      }
      return;
    }
    saveProgress();
    queue = List.of(nextQueue);
    index = nextIndex;
    current = queue[index];
    playing = current!.audioUrl.isNotEmpty;
    _restoreProgress(current!);
    if (startAt != null) {
      position = startAt;
      duration = Duration(milliseconds: next.durationMs);
      _lastSeekAt = DateTime.now();
    }
    _ended = false;
    final wasLoaded = _loaded;
    _loaded = false;
    _engineQueueIds = const [];
    // Web clears episode-end sleep when starting a loop-one track.
    if (isLoopingEpisode(current)) _stopAfterEpisode = false;
    error = playing ? null : '该节目没有可播放音频，请稍后重试';
    notifyListeners();
    if (skipAudio) {
      if (playing) {
        _recordHistory(current!);
        notifyListeners();
      }
      return;
    }
    if (current!.audioUrl.isEmpty) {
      // Don't leave the previous episode playing under an unplayable selection.
      if (wasLoaded) await _driveEngine(false, engine.stop);
      return;
    }
    await _play(reload: true, startAt: startAt);
  }

  Future<void> playEpisode(Episode episode, [List<Episode>? visibleQueue]) async {
    final nextQueue = visibleQueue != null && visibleQueue.isNotEmpty ? visibleQueue : (queue.isEmpty ? [episode] : queue);
    final found = nextQueue.indexWhere((item) => item.id == episode.id);
    final withEpisode = found >= 0 ? nextQueue : [...nextQueue, episode];
    await playQueue(withEpisode, found >= 0 ? found : withEpisode.length - 1);
  }

  Future<void> toggle() async {
    if (_liveEpisode != null) await _endLive(notify: true);
    final episode = current;
    if (episode == null) return;
    if (playing) {
      playing = false;
      notifyListeners();
      if (!skipAudio) await _driveEngine(false, engine.pause);
      return;
    }
    if (episode.audioUrl.isEmpty) {
      error = '该节目没有可播放音频，请稍后重试';
      notifyListeners();
      return;
    }
    error = null;
    playing = true;
    notifyListeners();
    await _play();
  }

  /// Reloads the current episode after a failure and seeks back to where it was.
  Future<void> retry() async {
    if (_liveEpisode != null) return retryLive();
    final episode = current;
    if (episode == null) return;
    if (episode.audioUrl.isEmpty) {
      error = '该节目没有可播放音频，请稍后重试';
      notifyListeners();
      return;
    }
    error = null;
    _ended = false;
    _loaded = false;
    _engineQueueIds = const [];
    playing = true;
    notifyListeners();
    await _play(reload: true);
    if (skipAudio && playing) {
      _recordHistory(episode);
      notifyListeners();
    }
  }

  Future<void> seek(Duration value) async {
    if (_liveEpisode != null) return;
    final episode = current;
    if (episode == null || episode.audioUrl.isEmpty) return;
    _ended = false;
    _lastSeekAt = DateTime.now();
    position = value;
    notifyListeners();
    if (!skipAudio && _loaded) await engine.seek(value);
  }

  Future<void> next() async {
    if (_liveEpisode != null) return;
    await _step(1);
  }

  Future<void> previous() async {
    if (_liveEpisode != null) return;
    await _step(-1);
  }

  /// Starts [episode] live. Any recording stays paused with its queue and
  /// position so stopping live returns to it (matching Web's LivePlayer).
  Future<void> playLive(Episode episode) async {
    if (episode.audioUrl.isEmpty) return;
    if (_liveEpisode?.id == episode.id) {
      await stopLive();
      return;
    }
    if (_liveEpisode != null) await _endLive(notify: false);
    saveProgress();
    final wasPlaying = playing;
    playing = false;
    _loaded = false;
    _engineQueueIds = const [];
    _liveEpisode = episode;
    _liveStatus = LivePlaybackStatus.connecting;
    _deferredEnginePlaying = null;
    notifyListeners();
    if (!skipAudio && wasPlaying) {
      try {
        await _driveEngine(false, engine.pause);
      } catch (_) {}
      if (_liveEpisode?.id != episode.id) return;
    }
    await _startLiveStream(episode);
  }

  /// Stops live playback and returns to the paused recording session.
  Future<void> stopLive() => _endLive(notify: true);

  /// Reconnects the current live stream after a failure or stall.
  Future<void> retryLive() async {
    final episode = _liveEpisode;
    if (episode == null || episode.audioUrl.isEmpty) return;
    await _startLiveStream(episode);
  }

  /// Refreshes the metadata of the active live stream without reconnecting.
  void updateLiveEpisode(Episode episode) {
    if (_liveEpisode?.id != episode.id) return;
    _liveEpisode = episode;
    notifyListeners();
  }

  Future<void> playNext(Episode episode) async {
    if (current?.id == episode.id) return;
    final next = queue.where((item) => item.id != episode.id).toList();
    final currentAt = next.indexWhere((item) => item.id == current?.id);
    final insertAt = (currentAt + 1).clamp(0, next.length);
    next.insert(insertAt, episode);
    queue = next;
    index = next.indexWhere((item) => item.id == current?.id);
    if (_loaded && episode.audioUrl.isNotEmpty) {
      final engineIds = [for (final item in next) if (item.audioUrl.isNotEmpty) item.id];
      final from = _engineQueueIds.indexOf(episode.id);
      final to = engineIds.indexOf(episode.id);
      final previous = _engineQueueIds;
      _engineQueueIds = engineIds;
      try {
        if (from >= 0) {
          if (from != to) await _driveEngine(playing, () => engine.moveAudioSource(from, to));
        } else if (to >= 0) {
          await _driveEngine(playing, () => engine.insertAudioSource(to, _audioSource(episode)));
        }
      } catch (_) {
        // Fall back to rebuilding the engine playlist on the next play.
        _engineQueueIds = previous;
        _loaded = false;
        _engineQueueIds = const [];
      }
    }
    notifyListeners();
  }

  Future<QueueRemoval?> removeFromQueue(int episodeId) async {
    final removed = queue.indexWhere((item) => item.id == episodeId);
    if (removed < 0) return null;
    final removedEpisode = queue[removed];
    final wasCurrent = removed == index;
    if (wasCurrent) saveProgress();
    final wasPlaying = playing;
    final removal = QueueRemoval(
      episode: removedEpisode,
      index: removed,
      wasCurrent: wasCurrent,
      wasPlaying: wasPlaying,
      previousQueue: queue,
      previousIndex: index,
      previousCurrent: current,
      previousPosition: position,
      previousDuration: duration,
      previousHistory: history,
      previousEnded: _ended,
    );
    final next = [...queue]..removeAt(removed);
    if (next.isEmpty) {
      queue = const [];
      index = -1;
      current = null;
      playing = false;
      position = Duration.zero;
      duration = Duration.zero;
      error = null;
      _ended = false;
      _stopAfterEpisode = false;
      _loaded = false;
      _engineQueueIds = const [];
      notifyListeners();
      if (!skipAudio) await _driveEngine(false, engine.stop);
      return removal;
    }
    if (wasCurrent) {
      // Move to the next playable item; fall back to the previous one at the tail.
      var replacement = -1;
      for (var cursor = removed; cursor < next.length; cursor++) {
        if (next[cursor].audioUrl.isNotEmpty) {
          replacement = cursor;
          break;
        }
      }
      if (replacement < 0) {
        for (var cursor = removed - 1; cursor >= 0; cursor--) {
          if (next[cursor].audioUrl.isNotEmpty) {
            replacement = cursor;
            break;
          }
        }
      }
      if (replacement < 0) {
        // Only unplayable items remain: keep the queue but stop playback.
        queue = next;
        index = removed.clamp(0, next.length - 1);
        current = next[index];
        playing = false;
        position = Duration.zero;
        duration = Duration.zero;
        error = wasPlaying ? '该节目没有可播放音频，请稍后重试' : null;
        _ended = false;
        _loaded = false;
        _engineQueueIds = const [];
        notifyListeners();
        if (!skipAudio) await _driveEngine(false, engine.stop);
        return removal;
      }
      queue = next;
      index = replacement;
      current = next[replacement];
      _restoreProgress(current!);
      _ended = false;
      error = null;
      if (!wasPlaying) {
        // Removing the current item while paused never starts playback and
        // never writes history; only the current pointer moves.
        playing = false;
        final wasLoaded = _loaded;
        _loaded = false;
        _engineQueueIds = const [];
        notifyListeners();
        if (!skipAudio && wasLoaded) {
          await _loadQueueOnEngine(initialPosition: position);
        }
        return removal;
      }
      playing = true;
      _loaded = false;
      _engineQueueIds = const [];
      notifyListeners();
      if (skipAudio) {
        _recordHistory(current!);
        notifyListeners();
        return removal;
      }
      await _play(reload: true);
      return removal;
    }
    queue = next;
    if (removed < index) index -= 1;
    if (_loaded && removedEpisode.audioUrl.isNotEmpty) {
      final engineAt = _engineQueueIds.indexOf(removedEpisode.id);
      if (engineAt >= 0) {
        _engineQueueIds = [..._engineQueueIds]..removeAt(engineAt);
        try {
          await _driveEngine(playing, () => engine.removeAudioSourceAt(engineAt));
        } catch (_) {
          // Fall back to rebuilding the engine playlist on the next play.
          _loaded = false;
          _engineQueueIds = const [];
        }
      }
    }
    notifyListeners();
    return removal;
  }

  /// Undoes [removeFromQueue]: the episode returns to its original position,
  /// and a removed current episode becomes current again. Playback resumes only
  /// if it was playing when the episode was removed.
  Future<void> undoRemove(QueueRemoval removal) async {
    if (removal.wasCurrent) {
      queue = List.of(removal.previousQueue);
      index = removal.previousIndex;
      current = removal.previousCurrent;
      position = removal.previousPosition;
      duration = removal.previousDuration;
      history = removal.previousHistory;
      _ended = removal.previousEnded;
      error = null;
      final liveActive = _liveEpisode != null;
      final episode = current;
      playing = removal.wasPlaying && !liveActive && (episode?.audioUrl.isNotEmpty ?? false);
      _loaded = false;
      _engineQueueIds = const [];
      notifyListeners();
      if (skipAudio || liveActive || episode == null || episode.audioUrl.isEmpty) return;
      final loaded = await _loadQueueOnEngine(initialPosition: position);
      if (!loaded) {
        error = '音频加载失败，请检查网络后重试';
        playing = false;
        notifyListeners();
        return;
      }
      if (!playing) return;
      try {
        await engine.play();
      } catch (_) {
        error = '音频加载失败，请检查网络后重试';
        playing = false;
        _loaded = false;
        _engineQueueIds = const [];
        notifyListeners();
      }
      return;
    }
    final restored = [...queue];
    final insertAt = removal.index.clamp(0, restored.length);
    restored.insert(insertAt, removal.episode);
    queue = restored;
    if (index >= insertAt) index += 1;
    if (_loaded && removal.episode.audioUrl.isNotEmpty) {
      final engineIds = [for (final item in restored) if (item.audioUrl.isNotEmpty) item.id];
      final to = engineIds.indexOf(removal.episode.id);
      final previous = _engineQueueIds;
      _engineQueueIds = engineIds;
      try {
        if (to >= 0) await _driveEngine(playing, () => engine.insertAudioSource(to, _audioSource(removal.episode)));
      } catch (_) {
        _engineQueueIds = previous;
        _loaded = false;
        _engineQueueIds = const [];
      }
    }
    notifyListeners();
  }

  Future<void> _play({bool reload = false, Duration? startAt}) async {
    if (skipAudio) return;
    if (_liveEpisode != null) return;
    final episode = current;
    if (episode == null || episode.audioUrl.isEmpty) return;
    if (error != null) {
      error = null;
      notifyListeners();
    }
    try {
      if (reload || !_loaded) {
        if (_ended) {
          _ended = false;
          position = Duration.zero;
        }
        // Restored sessions only seek back when the saved position is worth resuming.
        final initial = startAt ?? _resumePosition();
        if (initial != position) {
          position = initial;
          notifyListeners();
        }
        final loaded = await _loadQueueOnEngine(initialPosition: initial);
        if (!loaded) {
          error = '音频加载失败，请检查网络后重试';
          playing = false;
          _loaded = false;
          _engineQueueIds = const [];
          notifyListeners();
          return;
        }
      } else {
        await _syncLoopMode();
        if (_ended) await _restartFromQueueEnd();
      }
      // An external pause/stop that arrived while loading wins over play().
      if (!playing) return;
      await engine.play();
      // History is written only once playback actually starts.
      if (current?.id == episode.id) _recordHistory(episode);
      if (error != null) error = null;
      notifyListeners();
    } catch (_) {
      error = '音频加载失败，请检查网络后重试';
      playing = false;
      _ended = false;
      _loaded = false;
      _engineQueueIds = const [];
      notifyListeners();
    }
  }

  Duration _resumePosition() => canResume(position, duration) ? position : Duration.zero;

  /// Restarts the loaded episode from 0:00 after it finished at the queue end.
  Future<void> _restartFromQueueEnd() async {
    _ended = false;
    position = Duration.zero;
    _lastSeekAt = DateTime.now();
    notifyListeners();
    if (skipAudio || !_loaded) return;
    try {
      await _driveEngine(playing, () => engine.seek(Duration.zero));
    } catch (_) {}
  }

  void _recordHistory(Episode episode) {
    history = [
      episode,
      ...history.where((item) => item.id != episode.id),
    ].take(100).toList();
  }

  /// The last playable episode finished. Keep the playlist loaded so the next
  /// play replays from 0:00, and stop at the end instead of leaving the UI
  /// showing a playing state.
  Future<void> _finishQueue() async {
    if (_liveEpisode != null || current == null) return;
    _ended = true;
    playing = false;
    position = duration > Duration.zero ? duration : Duration(milliseconds: current!.durationMs);
    await _pauseEngine();
    // Leave the completed state at 0:00 so just_audio_background's notification
    // play() replays this episode instead of skipping to queue item 0.
    if (_loaded && !skipAudio) {
      _lastSeekAt = DateTime.now();
      try {
        await _driveEngine(false, () => engine.seek(Duration.zero));
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Loads every playable queue item into the engine playlist and points the
  /// engine at [current]. Returns false when the platform rejected the load.
  Future<bool> _loadQueueOnEngine({required Duration initialPosition}) async {
    final episode = current;
    if (episode == null || episode.audioUrl.isEmpty) return false;
    final playable = [for (final item in queue) if (item.audioUrl.isNotEmpty) item];
    var engineIndex = playable.indexWhere((item) => item.id == episode.id);
    if (engineIndex < 0) {
      playable.add(episode);
      engineIndex = playable.length - 1;
    }
    final sources = [for (final item in playable) _audioSource(item)];
    _engineQueueIds = [for (final item in playable) item.id];
    try {
      await _driveEngine(
        playing,
        () => engine.setAudioSources(
          sources,
          initialIndex: engineIndex,
          initialPosition: initialPosition > Duration.zero ? initialPosition : null,
        ),
      );
      _loaded = true;
      if (engine.speed != library.speed && !isLoopingEpisode(current)) await engine.setSpeed(library.speed);
      if (isLoopingEpisode(current) && engine.speed != 1) await engine.setSpeed(1);
      await _syncLoopMode();
      _syncListening();
      return true;
    } catch (_) {
      _loaded = false;
      _engineQueueIds = const [];
      return false;
    }
  }

  Future<void> _syncLoopMode() async {
    if (skipAudio || !_loaded || _liveEpisode != null) return;
    final mode = isLoopingEpisode(current) || _stopAfterEpisode ? LoopMode.one : LoopMode.off;
    if (engine.loopMode == mode) return;
    await _driveEngine(playing, () => engine.setLoopMode(mode));
  }

  void _requestLoopModeSync() {
    unawaited(_syncLoopMode().catchError((Object _) {}));
  }

  Future<T> _driveEngine<T>(bool expectedPlaying, Future<T> Function() command) async {
    _drivingEngine++;
    _expectedEnginePlaying = expectedPlaying;
    try {
      return await command();
    } finally {
      _drivingEngine--;
      if (_drivingEngine == 0) {
        final deferred = _deferredEnginePlaying;
        _deferredEnginePlaying = null;
        if (deferred != null) _applyEnginePlaying(deferred);
      }
    }
  }

  void _onEnginePlaying(bool value) {
    if (_drivingEngine > 0) {
      if (value != _expectedEnginePlaying) _deferredEnginePlaying = value;
      return;
    }
    _applyEnginePlaying(value);
  }

  void _applyEnginePlaying(bool value) {
    if (_liveEpisode != null) {
      // Live status comes from playerStateStream; an external pause while
      // playing stops the stream (matching Web's MediaSession pause handler).
      if (!value && _liveStatus == LivePlaybackStatus.playing) unawaited(stopLive());
      return;
    }
    if (value == playing) return;
    playing = value;
    notifyListeners();
    // A notification/lockscreen play after the queue end replays from 0:00.
    if (value && _ended) unawaited(_restartFromQueueEnd());
  }

  void _onEnginePlayerState(PlayerState state) {
    _syncListening();
    if (_drivingEngine > 0) return;
    if (_liveEpisode != null) {
      _onLivePlayerState(state);
      return;
    }
    if (state.processingState != ProcessingState.idle) return;
    if (!_loaded || current == null) return;
    // Load errors also switch the engine to idle; those are handled by _play.
    if (engine.playbackEvent.errorCode != null) return;
    // On Android the native dispose broadcasts idle on a background stop. The
    // iOS player ends its event stream without an idle event, so there a stop
    // is only visible as playing=false (same as pause).
    _handleExternalStop();
  }

  void _onEngineError(PlayerException error) {
    if (_liveEpisode != null) {
      if (_liveStarting) return;
      _failLive();
      return;
    }
    _handlePlaybackError();
  }

  /// A recording failed (network loss, decode error, load rejection). Keep the
  /// queue and position so the mini player can offer 重试.
  void _handlePlaybackError() {
    if (_liveEpisode != null || current == null) return;
    playing = false;
    _ended = false;
    _loaded = false;
    _engineQueueIds = const [];
    error = '音频加载失败，请检查网络后重试';
    notifyListeners();
    unawaited(_pauseEngine());
  }

  void _onLivePlayerState(PlayerState state) {
    if (_liveEpisode == null || _liveStarting) return;
    final processing = state.processingState;
    if (engine.playbackEvent.errorCode != null) {
      _failLive();
      return;
    }
    if (processing == ProcessingState.completed) {
      // A finished stream ends live playback, matching Web's LivePlayer onEnded.
      unawaited(stopLive());
      return;
    }
    if (processing == ProcessingState.idle) {
      // A stop from the notification/lockscreen/car unit ends live playback.
      if (_liveStatus == LivePlaybackStatus.playing || _liveStatus == LivePlaybackStatus.connecting) {
        unawaited(stopLive());
      }
      return;
    }
    if (processing == ProcessingState.ready) {
      if (state.playing) {
        _setLiveStatus(LivePlaybackStatus.playing);
      } else if (_liveStatus == LivePlaybackStatus.playing) {
        unawaited(stopLive());
      }
      return;
    }
    if (processing == ProcessingState.buffering && _liveStatus == LivePlaybackStatus.playing) {
      // A stall after playing returns to connecting with the connect timeout.
      _setLiveStatus(LivePlaybackStatus.connecting);
      _armLiveConnectTimer();
    }
  }

  Future<void> _startLiveStream(Episode episode) async {
    _cancelLiveConnectTimer();
    final attempt = ++_liveAttempt;
    _setLiveStatus(LivePlaybackStatus.connecting);
    _armLiveConnectTimer();
    if (skipAudio) {
      _cancelLiveConnectTimer();
      _setLiveStatus(LivePlaybackStatus.playing);
      return;
    }
    _liveStarting = true;
    try {
      if (engine.speed != 1) await engine.setSpeed(1);
      if (engine.loopMode != LoopMode.off) {
        await _driveEngine(false, () => engine.setLoopMode(LoopMode.off));
      }
      if (_liveEpisode == null || _liveAttempt != attempt) return;
      await _driveEngine(false, () => engine.setAudioSource(_audioSource(episode)));
      if (_liveEpisode == null || _liveAttempt != attempt) return;
      _liveStarting = false;
      // Let the engine's playing/state events through so the status becomes playing.
      await engine.play();
    } catch (_) {
      if (_liveEpisode == null || _liveAttempt != attempt) return;
      _failLive();
    } finally {
      if (_liveAttempt == attempt) _liveStarting = false;
    }
  }

  Future<void> _endLive({required bool notify}) async {
    if (_liveEpisode == null) return;
    _liveAttempt++;
    _liveStarting = false;
    _cancelLiveConnectTimer();
    _liveEpisode = null;
    _liveStatus = LivePlaybackStatus.idle;
    _loaded = false;
    _engineQueueIds = const [];
    if (notify) notifyListeners();
    if (!skipAudio) {
      try {
        await _driveEngine(false, engine.stop);
      } catch (_) {}
    }
  }

  void _failLive() {
    if (_liveEpisode == null || _liveStatus == LivePlaybackStatus.failed) return;
    _liveAttempt++;
    _liveStarting = false;
    _cancelLiveConnectTimer();
    _liveStatus = LivePlaybackStatus.failed;
    notifyListeners();
    if (!skipAudio) unawaited(_stopLiveEngine());
  }

  /// Stops the live engine so a retry starts from a clean platform; pausing a
  /// load that never completes would leave just_audio waiting on it.
  Future<void> _stopLiveEngine() async {
    try {
      await _driveEngine(false, engine.stop);
    } catch (_) {}
  }

  void _setLiveStatus(LivePlaybackStatus status) {
    if (_liveStatus == status) return;
    _liveStatus = status;
    if (status == LivePlaybackStatus.playing) _cancelLiveConnectTimer();
    notifyListeners();
  }

  void _armLiveConnectTimer() {
    _cancelLiveConnectTimer();
    if (skipAudio) return;
    _liveConnectTimer = Timer(liveConnectTimeout, () {
      _liveConnectTimer = null;
      if (_liveEpisode != null && _liveStatus != LivePlaybackStatus.playing) _failLive();
    });
  }

  void _cancelLiveConnectTimer() {
    _liveConnectTimer?.cancel();
    _liveConnectTimer = null;
  }

  /// A stop from the notification/lockscreen/car unit ends the playback
  /// session: clear current/queue so the mini player disappears (matching
  /// removeFromQueue's empty-queue stop), keep history, and reload the queue
  /// on the next play. Pause from those controls only sets [playing] to false
  /// and keeps the resumable session.
  void _handleExternalStop() {
    saveProgress();
    queue = const [];
    index = -1;
    current = null;
    playing = false;
    position = Duration.zero;
    duration = Duration.zero;
    error = null;
    _ended = false;
    _stopAfterEpisode = false;
    _loaded = false;
    _engineQueueIds = const [];
    notifyListeners();
  }

  void _onEngineIndex(int? engineIndex) {
    if (_drivingEngine > 0 || !_loaded || _liveEpisode != null) return;
    if (engineIndex == null || engineIndex < 0 || engineIndex >= _engineQueueIds.length) return;
    final id = _engineQueueIds[engineIndex];
    if (current?.id == id) return;
    final queueIndex = queue.indexWhere((episode) => episode.id == id);
    if (queueIndex < 0) return;
    // Notification/lockscreen/car skip or auto-advance at the end of an episode.
    final episode = queue[queueIndex];
    saveProgress();
    index = queueIndex;
    current = episode;
    _restoreProgress(episode);
    duration = engine.duration ?? duration;
    final resume = position;
    final speed = isLoopingEpisode(episode) ? 1.0 : library.speed;
    scheduleMicrotask(() {
      if (current != episode || isLive || !_loaded) return;
      if (resume > Duration.zero) unawaited(seek(resume));
      if (engine.speed != speed) unawaited(engine.setSpeed(speed));
    });
    error = null;
    _ended = false;
    if (isLoopingEpisode(episode)) _stopAfterEpisode = false;
    _recordHistory(episode);
    notifyListeners();
    _requestLoopModeSync();
  }

  void _onPositionDiscontinuity(PositionDiscontinuity discontinuity) {
    if (_drivingEngine > 0 || _liveEpisode != null) return;
    if (discontinuity.reason != PositionDiscontinuityReason.autoAdvance) return;
    // A different index is a skip/auto-advance, mapped by _onEngineIndex.
    final previous = discontinuity.previousEvent.currentIndex;
    if (previous != discontinuity.event.currentIndex) {
      if (previous != null && previous >= 0 && previous < _engineQueueIds.length) {
        final finished = queue.where((e) => e.id == _engineQueueIds[previous]).firstOrNull;
        library.recordProgress(finished, Duration.zero, Duration.zero, done: true);
      }
      return;
    }
    // Same item restarted: loop-one episodes keep looping; the episode-end
    // sleep timer uses LoopMode.one as its completion signal, so pause here.
    if (!_stopAfterEpisode || isLoopingEpisode(current)) return;
    saveProgress(done: true);
    _stopAfterEpisode = false;
    playing = false;
    position = Duration.zero;
    notifyListeners();
    // positionDiscontinuityStream fires synchronously inside just_audio's event
    // dispatch, so drive the engine on the next microtask.
    scheduleMicrotask(() {
      unawaited(_pauseEngine());
      _requestLoopModeSync();
    });
  }

  Future<void> _pauseEngine() async {
    if (skipAudio) return;
    try {
      await _driveEngine(false, engine.pause);
    } catch (_) {}
  }

  AudioSource _audioSource(Episode episode) => AudioSource.uri(Uri.parse(episode.audioUrl), tag: _mediaItem(episode));

  MediaItem _mediaItem(Episode episode) {
    final art = _notificationArtUri(episode);
    return MediaItem(
      id: '${episode.id}',
      title: episode.title,
      album: episode.albumName.isEmpty ? 'NIO Radio' : episode.albumName,
      artist: episode.host.isEmpty ? 'NIO Radio' : episode.host,
      artUri: art,
      duration: episode.isLive || episode.durationMs <= 0 ? null : Duration(milliseconds: episode.durationMs),
    );
  }

  Uri? _notificationArtUri(Episode episode) {
    final pic = episode.albumPic;
    if (pic.isEmpty) return null;
    if (pic.startsWith('asset:')) {
      // Lock-screen art needs an http(s) URI; bundled covers also live on the web CDN.
      return Uri.parse(whiteNoiseCoverLightUrl);
    }
    return Uri.parse(pic);
  }

  Future<void> _step(int direction) async {
    var cursor = index + direction;
    while (cursor >= 0 && cursor < queue.length) {
      if (queue[cursor].audioUrl.isNotEmpty) {
        await playQueue(queue, cursor);
        return;
      }
      cursor += direction;
    }
  }

  @override
  void dispose() {
    _cancelLiveConnectTimer();
    unawaited(_positionSub?.cancel());
    unawaited(_durationSub?.cancel());
    unawaited(_completeSub?.cancel());
    unawaited(_playingSub?.cancel());
    unawaited(_playerStateSub?.cancel());
    unawaited(_indexSub?.cancel());
    unawaited(_discontinuitySub?.cancel());
    unawaited(_errorSub?.cancel());
    library.dispose();
    _owned?.dispose();
    super.dispose();
  }
}
