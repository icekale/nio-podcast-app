import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/player.dart';

import 'support/fake_just_audio.dart';

Episode _episode(int id, {String? audioUrl}) => Episode(
      id: id,
      title: '节目$id',
      albumId: 1,
      albumName: '专辑$id',
      albumPic: '',
      host: '主播$id',
      durationMs: 60000,
      onlineTime: 0,
      audioUrl: audioUrl ?? 'https://cdn.example/$id.m4a',
    );

class _Harness {
  _Harness() {
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    engine = AudioPlayer();
    player = RadioPlayer(audio: engine);
  }

  late final FakeJustAudioPlatform platform;
  late final AudioPlayer engine;
  late final RadioPlayer player;

  FakeAudioPlayer get fake => platform.last;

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

  group('P1-1 queue end and resume protection', () {
    test('canResume requires >10s elapsed and >=30s remaining with a known duration', () {
      expect(canResume(const Duration(seconds: 10), const Duration(minutes: 5)), isFalse);
      expect(canResume(const Duration(seconds: 11), const Duration(seconds: 41)), isTrue);
      expect(canResume(const Duration(seconds: 11), const Duration(seconds: 40)), isFalse);
      expect(canResume(const Duration(minutes: 59, seconds: 55), const Duration(minutes: 60)), isFalse);
      expect(canResume(const Duration(minutes: 60), const Duration(minutes: 60)), isFalse);
      expect(canResume(const Duration(seconds: 30), Duration.zero), isFalse);
    });

    test('completion at the queue end stops at 100% and replay seeks to 0:00', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();
      h.fake.emitIndex(1);
      await pumpEventQueue();
      expect(h.player.current?.id, 2);
      expect(h.player.playing, isTrue);

      var notified = 0;
      h.player.addListener(() => notified++);

      h.fake.emitCompleted();
      await pumpEventQueue();

      expect(h.player.ended, isTrue);
      expect(h.player.playing, isFalse);
      expect(h.player.position.inSeconds, h.player.duration.inSeconds);
      expect(h.player.position.inSeconds, 60);
      expect(h.player.current?.id, 2);
      expect(h.player.index, 1);
      expect(h.player.queue.map((episode) => episode.id), [1, 2]);
      expect(h.fake.pauseCalls, greaterThan(0));
      expect(h.engine.playing, isFalse);
      expect(notified, greaterThan(0));

      // The playlist stays loaded, so the next play is a replay from 0:00.
      final loadsBefore = h.platform.loadRequests.length;
      await h.player.toggle();
      await pumpEventQueue();

      expect(h.player.ended, isFalse);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
      expect(h.player.position.inSeconds, 0);
      expect(h.fake.seekRequests.last.position, Duration.zero);
      expect(h.platform.loadRequests, hasLength(loadsBefore));
    });

    test('a notification play after the queue end replays from 0:00', () async {
      await h.player.playQueue([_episode(1)], 0);
      await pumpEventQueue();
      h.fake.emitCompleted();
      await pumpEventQueue();
      expect(h.player.ended, isTrue);
      expect(h.engine.playing, isFalse);

      h.fake.emitPlaying(true);
      await pumpEventQueue();

      expect(h.player.playing, isTrue);
      expect(h.player.ended, isFalse);
      expect(h.player.position.inSeconds, 0);
      expect(h.fake.seekRequests.last.position, Duration.zero);
      expect(h.platform.loadRequests, hasLength(1));
    });

    test('a notification play after the queue end replays the last episode, not the first', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();
      h.fake.emitIndex(1);
      await pumpEventQueue();
      expect(h.player.current?.id, 2);

      h.fake.emitCompleted();
      await pumpEventQueue();
      expect(h.player.ended, isTrue);

      // just_audio_background's play() skips to item 0 while the engine is completed.
      if (h.fake.state == ProcessingStateMessage.completed) {
        h.fake.emitIndex(0);
        await pumpEventQueue();
      }
      h.fake.emitPlaying(true);
      await pumpEventQueue();

      expect(h.player.current?.id, 2);
      expect(h.player.index, 1);
      expect(h.player.ended, isFalse);
      expect(h.player.playing, isTrue);
      expect(h.player.position.inSeconds, 0);
    });

    test('a second completion after replay stops at the end again', () async {
      await h.player.playQueue([_episode(1)], 0);
      await pumpEventQueue();
      h.fake.emitCompleted();
      await pumpEventQueue();
      expect(h.player.ended, isTrue);

      await h.player.toggle();
      await pumpEventQueue();
      expect(h.player.ended, isFalse);
      expect(h.player.playing, isTrue);

      h.fake.emitCompleted();
      await pumpEventQueue();
      expect(h.player.ended, isTrue);
      expect(h.player.playing, isFalse);
      expect(h.player.position.inSeconds, 60);
    });

    test('completion with a playable neighbour advances to the next episode', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();

      h.fake.emitCompleted();
      await pumpEventQueue();

      expect(h.player.current?.id, 2);
      expect(h.player.index, 1);
      expect(h.player.playing, isTrue);
      expect(h.player.ended, isFalse);
      expect(h.platform.loadRequests, hasLength(2));
      expect(h.platform.loadRequests.last.initialIndex, 1);
    });

    test('restoring 59:55 of 60:00 starts from the beginning', () async {
      h.player.restore(
        queue: [_episode(1), _episode(2)],
        index: 0,
        history: const [],
        position: const Duration(minutes: 59, seconds: 55),
        duration: const Duration(minutes: 60),
      );
      await h.player.toggle();
      await pumpEventQueue();

      final request = h.platform.loadRequests.single;
      expect(request.initialIndex, 0);
      expect(request.initialPosition, isNull);
      expect(h.player.position.inSeconds, 0);
      expect(h.player.playing, isTrue);
      expect(h.player.ended, isFalse);
    });

    test('restoring 60:00 of 60:00 starts from the beginning', () async {
      h.player.restore(
        queue: [_episode(1)],
        index: 0,
        history: const [],
        position: const Duration(minutes: 60),
        duration: const Duration(minutes: 60),
      );
      await h.player.toggle();
      await pumpEventQueue();

      expect(h.platform.loadRequests.single.initialPosition, isNull);
      expect(h.player.position.inSeconds, 0);
    });

    test('restoring with an unknown duration does not seek back', () async {
      h.player.restore(
        queue: [_episode(1)],
        index: 0,
        history: const [],
        position: const Duration(seconds: 45),
      );
      await h.player.toggle();
      await pumpEventQueue();

      expect(h.platform.loadRequests.single.initialPosition, isNull);
      expect(h.player.position.inSeconds, 0);
    });

    test('restoring 10s into an episode does not seek back', () async {
      h.player.restore(
        queue: [_episode(1)],
        index: 0,
        history: const [],
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 60),
      );
      await h.player.toggle();
      await pumpEventQueue();

      expect(h.platform.loadRequests.single.initialPosition, isNull);
      expect(h.player.position.inSeconds, 0);
    });

    test('restoring a mid-episode position seeks back to it', () async {
      h.player.restore(
        queue: [_episode(1)],
        index: 0,
        history: const [],
        position: const Duration(seconds: 20),
        duration: const Duration(minutes: 60),
      );
      await h.player.toggle();
      await pumpEventQueue();

      expect(h.platform.loadRequests.single.initialPosition, const Duration(seconds: 20));
      expect(h.player.position.inSeconds, 20);
      expect(h.player.playing, isTrue);
    });
  });

  group('P1-2 error retry', () {
    test('a mid-play error stops playback, keeps the queue and retry seeks back', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();
      h.fake.emitPosition(const Duration(seconds: 20));
      await pumpEventQueue();
      expect(h.player.position.inSeconds, 20);

      var notified = 0;
      h.player.addListener(() => notified++);

      h.fake.emitError(2);
      await pumpEventQueue();

      expect(h.player.playing, isFalse);
      expect(h.player.error, '音频加载失败，请检查网络后重试');
      expect(h.player.current?.id, 1);
      expect(h.player.queue, hasLength(2));
      expect(h.player.position.inSeconds, 20);
      expect(h.player.history.map((episode) => episode.id), [1]);
      expect(h.engine.playing, isFalse);
      expect(h.player.ended, isFalse);
      expect(notified, greaterThan(0));

      // Retry reloads the source and seeks back to where it failed.
      await h.player.retry();
      await pumpEventQueue();

      expect(h.player.error, isNull);
      expect(h.player.playing, isTrue);
      expect(h.player.current?.id, 1);
      expect(h.engine.playing, isTrue);
      final request = h.platform.loadRequests.last;
      expect(request.initialIndex, 0);
      expect(request.initialPosition, const Duration(seconds: 20));
      expect(h.player.position.inSeconds, 20);
    });

    test('a load failure sets a readable error and retry clears it on success', () async {
      h.platform.failLoad = true;
      await h.player.playQueue([_episode(1)], 0);
      await pumpEventQueue();

      expect(h.player.playing, isFalse);
      expect(h.player.error, '音频加载失败，请检查网络后重试');
      expect(h.player.current?.id, 1);
      expect(h.player.queue, hasLength(1));
      // History is only written once playback actually starts.
      expect(h.player.history, isEmpty);

      h.platform.failLoad = false;
      if (h.platform.players.isNotEmpty) h.fake.failLoad = false;
      await h.player.retry();
      await pumpEventQueue();

      expect(h.player.error, isNull);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
      expect(h.player.history.map((episode) => episode.id), [1]);
    });

    test('toggling play clears the error when playback succeeds', () async {
      h.platform.failLoad = true;
      await h.player.playQueue([_episode(1)], 0);
      await pumpEventQueue();
      expect(h.player.error, isNotNull);

      h.platform.failLoad = false;
      if (h.platform.players.isNotEmpty) h.fake.failLoad = false;
      await h.player.toggle();
      await pumpEventQueue();

      expect(h.player.error, isNull);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
    });

    test('an empty audioUrl keeps the error and never loads the engine', () async {
      await h.player.playQueue([_episode(1, audioUrl: '')], 0);
      await pumpEventQueue();
      expect(h.player.playing, isFalse);
      expect(h.player.error, '该节目没有可播放音频，请稍后重试');
      expect(h.platform.loadRequests, isEmpty);

      await h.player.seek(const Duration(seconds: 5));
      expect(h.player.position.inSeconds, 0);

      await h.player.toggle();
      await pumpEventQueue();
      expect(h.player.playing, isFalse);
      expect(h.platform.loadRequests, isEmpty);
    });
  });

  group('P1-3 remove current item', () {
    test('removing the current item while paused keeps it paused and writes no history', () async {
      await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 0);
      await pumpEventQueue();
      await h.player.toggle();
      await pumpEventQueue();
      expect(h.player.playing, isFalse);
      expect(h.player.history.map((episode) => episode.id), [1]);

      var notified = 0;
      h.player.addListener(() => notified++);
      final playCallsBefore = h.fake.playCalls;

      final removal = await h.player.removeFromQueue(1);
      await pumpEventQueue();

      expect(removal?.episode.id, 1);
      expect(removal?.wasCurrent, isTrue);
      expect(removal?.wasPlaying, isFalse);
      expect(h.player.queue.map((episode) => episode.id), [2, 3]);
      expect(h.player.index, 0);
      expect(h.player.current?.id, 2);
      expect(h.player.position.inSeconds, 0);
      expect(h.player.duration, Duration.zero);
      expect(h.player.playing, isFalse);
      expect(h.engine.playing, isFalse);
      expect(h.fake.playCalls, playCallsBefore);
      // Removing the current item while paused never records the replacement.
      expect(h.player.history.map((episode) => episode.id), [1]);
      expect(notified, greaterThan(0));

      // The engine playlist was updated in place for the next play.
      expect(h.fake.sequence.map((source) => (source.tag as MediaItem).id), ['2', '3']);
      expect(h.engine.currentIndex, 0);

      // Starting playback later plays the new current from 0:00.
      await h.player.toggle();
      await pumpEventQueue();
      expect(h.player.current?.id, 2);
      expect(h.player.playing, isTrue);
      expect(h.player.history.first.id, 2);
    });

    test('removing the current item while playing loads the next playable item and keeps playing', () async {
      await h.player.playQueue([_episode(1), _episode(2, audioUrl: ''), _episode(3)], 0);
      await pumpEventQueue();
      expect(h.player.playing, isTrue);

      final removal = await h.player.removeFromQueue(1);
      await pumpEventQueue();

      expect(removal?.wasCurrent, isTrue);
      expect(removal?.wasPlaying, isTrue);
      expect(h.player.queue.map((episode) => episode.id), [2, 3]);
      expect(h.player.index, 1);
      expect(h.player.current?.id, 3);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
      expect(h.player.history.first.id, 3);
      expect(h.fake.sequence.map((source) => (source.tag as MediaItem).id), ['3']);
      expect(h.platform.loadRequests, hasLength(2));
    });

    test('removing the last item while playing falls back to the previous playable item', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();
      h.fake.emitIndex(1);
      await pumpEventQueue();
      expect(h.player.current?.id, 2);

      await h.player.removeFromQueue(2);
      await pumpEventQueue();

      expect(h.player.queue.map((episode) => episode.id), [1]);
      expect(h.player.index, 0);
      expect(h.player.current?.id, 1);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
      expect(h.player.history.first.id, 1);
    });

    test('removing the current item while playing writes no history if the load fails', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();
      expect(h.player.history.map((episode) => episode.id), [1]);

      h.platform.failLoad = true;
      if (h.platform.players.isNotEmpty) h.fake.failLoad = true;
      await h.player.removeFromQueue(1);
      await pumpEventQueue();

      expect(h.player.current?.id, 2);
      expect(h.player.playing, isFalse);
      expect(h.player.error, '音频加载失败，请检查网络后重试');
      expect(h.player.history.map((episode) => episode.id), [1]);
    });

    test('removing the only item clears the session and undo restores playback', () async {
      await h.player.playQueue([_episode(1)], 0);
      await pumpEventQueue();
      h.fake.emitPosition(const Duration(seconds: 20));
      await pumpEventQueue();

      final removal = await h.player.removeFromQueue(1);
      await pumpEventQueue();

      expect(removal?.wasPlaying, isTrue);
      expect(h.player.current, isNull);
      expect(h.player.queue, isEmpty);
      expect(h.player.playing, isFalse);

      await h.player.undoRemove(removal!);
      await pumpEventQueue();

      expect(h.player.queue.map((episode) => episode.id), [1]);
      expect(h.player.index, 0);
      expect(h.player.current?.id, 1);
      expect(h.player.position.inSeconds, 20);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
      expect(h.player.history.map((episode) => episode.id), [1]);
    });

    test('undo of a paused current removal restores the queue, position and paused state', () async {
      await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 1);
      await pumpEventQueue();
      h.fake.emitPosition(const Duration(seconds: 20));
      await pumpEventQueue();
      await h.player.toggle();
      await pumpEventQueue();
      expect(h.player.playing, isFalse);
      expect(h.player.current?.id, 2);
      expect(h.player.history.map((episode) => episode.id), [2]);

      final removal = await h.player.removeFromQueue(2);
      await pumpEventQueue();
      expect(h.player.current?.id, 3);
      expect(h.player.playing, isFalse);
      expect(h.player.history.map((episode) => episode.id), [2]);

      await h.player.undoRemove(removal!);
      await pumpEventQueue();

      expect(h.player.queue.map((episode) => episode.id), [1, 2, 3]);
      expect(h.player.index, 1);
      expect(h.player.current?.id, 2);
      expect(h.player.position.inSeconds, 20);
      expect(h.player.playing, isFalse);
      expect(h.engine.playing, isFalse);
      expect(h.player.history.map((episode) => episode.id), [2]);
      expect(h.fake.sequence.map((source) => (source.tag as MediaItem).id), ['1', '2', '3']);
      expect(h.engine.currentIndex, 1);
    });

    test('undo of a playing current removal resumes it and drops the replacement history', () async {
      await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 0);
      await pumpEventQueue();
      h.fake.emitPosition(const Duration(seconds: 20));
      await pumpEventQueue();
      expect(h.player.playing, isTrue);

      final removal = await h.player.removeFromQueue(1);
      await pumpEventQueue();
      expect(h.player.current?.id, 2);
      expect(h.player.playing, isTrue);
      expect(h.player.history.map((episode) => episode.id), [2, 1]);

      await h.player.undoRemove(removal!);
      await pumpEventQueue();

      expect(h.player.queue.map((episode) => episode.id), [1, 2, 3]);
      expect(h.player.index, 0);
      expect(h.player.current?.id, 1);
      expect(h.player.position.inSeconds, 20);
      expect(h.player.playing, isTrue);
      expect(h.engine.playing, isTrue);
      expect(h.player.history.map((episode) => episode.id), [1]);
      expect(h.fake.sequence.map((source) => (source.tag as MediaItem).id), ['1', '2', '3']);
      expect(h.engine.currentIndex, 0);
    });

    test('undo of removing the current item at the queue end restores the ended state', () async {
      await h.player.playQueue([_episode(1), _episode(2)], 0);
      await pumpEventQueue();
      h.fake.emitIndex(1);
      await pumpEventQueue();
      h.fake.emitCompleted();
      await pumpEventQueue();
      expect(h.player.ended, isTrue);

      final removal = await h.player.removeFromQueue(2);
      await pumpEventQueue();
      expect(h.player.current?.id, 1);
      expect(h.player.ended, isFalse);

      await h.player.undoRemove(removal!);
      await pumpEventQueue();
      expect(h.player.queue.map((episode) => episode.id), [1, 2]);
      expect(h.player.index, 1);
      expect(h.player.current?.id, 2);
      expect(h.player.ended, isTrue);
      expect(h.player.playing, isFalse);
      expect(h.player.position.inSeconds, 60);
    });

    test('undo of a non-current removal re-inserts the item at its original position', () async {
      await h.player.playQueue([_episode(1), _episode(2), _episode(3)], 1);
      await pumpEventQueue();
      expect(h.player.current?.id, 2);
      expect(h.engine.currentIndex, 1);

      final removal = await h.player.removeFromQueue(1);
      await pumpEventQueue();
      expect(h.player.queue.map((episode) => episode.id), [2, 3]);
      expect(h.player.index, 0);
      expect(h.fake.sequence.map((source) => (source.tag as MediaItem).id), ['2', '3']);

      await h.player.undoRemove(removal!);
      await pumpEventQueue();

      expect(h.player.queue.map((episode) => episode.id), [1, 2, 3]);
      expect(h.player.index, 1);
      expect(h.player.current?.id, 2);
      expect(h.player.playing, isTrue);
      expect(h.fake.sequence.map((source) => (source.tag as MediaItem).id), ['1', '2', '3']);
      expect(h.engine.currentIndex, 1);
      expect(h.engine.hasPrevious, isTrue);
      expect(h.engine.hasNext, isTrue);
    });
  });
}
