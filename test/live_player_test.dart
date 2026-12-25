import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/player.dart';

import 'support/fake_just_audio.dart';

Episode _episode(int id, {String title = ''}) => Episode(
      id: id,
      title: title.isEmpty ? '节目$id' : title,
      albumId: 1,
      albumName: '专辑$id',
      albumPic: '',
      host: '主播$id',
      durationMs: 60000,
      onlineTime: 0,
      audioUrl: 'https://cdn.example/$id.m4a',
    );

Episode _live({int id = -101, String title = '特别现场', String audioUrl = 'https://cdn.example/live.m3u8'}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: 'NIO Radio',
      albumPic: '',
      host: '主播',
      durationMs: 0,
      onlineTime: 0,
      audioUrl: audioUrl,
      playbackMode: 'live',
      liveAddress: audioUrl,
    );

class _Harness {
  _Harness({Duration liveConnectTimeout = const Duration(seconds: 15)}) {
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    engine = AudioPlayer();
    player = RadioPlayer(audio: engine, liveConnectTimeout: liveConnectTimeout);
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

  test('playLive pauses the recording and loads the stream with a MediaItem tag', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    expect(h.player.playing, isTrue);

    final live = _live();
    await h.player.playLive(live);
    await pumpEventQueue();

    expect(h.player.liveEpisode?.id, live.id);
    expect(h.player.isLive, isTrue);
    expect(h.player.liveStatus, LivePlaybackStatus.playing);
    expect(h.player.livePlaying, isTrue);
    expect(h.player.playing, isFalse);
    // The recording session stays intact so stopping live returns to it paused.
    expect(h.player.current?.id, 1);
    expect(h.player.queue.map((episode) => episode.id), [1, 2]);
    expect(h.player.history.map((episode) => episode.id), [1]);

    expect(h.fake.pauseCalls, 1);
    expect(h.engine.loopMode, LoopMode.off);
    final request = h.platform.loadRequests.last;
    final source = request.audioSourceMessage;
    expect(source, isA<ConcatenatingAudioSourceMessage>());
    final children = (source as ConcatenatingAudioSourceMessage).children;
    expect(children, hasLength(1));
    final child = children.single;
    expect(child, isA<UriAudioSourceMessage>());
    expect((child as UriAudioSourceMessage).uri, 'https://cdn.example/live.m3u8');
    final item = (child as IndexedAudioSourceMessage).tag as MediaItem;
    expect(item.id, '${live.id}');
    expect(item.title, '特别现场');
    expect(item.duration, isNull);
    expect(h.fake.sequence.single.uri, 'https://cdn.example/live.m3u8');
  });

  test('live load failure shows failed and retry reconnects', () async {
    h.platform.failLoad = true;
    final live = _live();
    await h.player.playLive(live);
    await pumpEventQueue();

    expect(h.player.liveEpisode?.id, live.id);
    expect(h.player.liveStatus, LivePlaybackStatus.failed);
    expect(h.player.liveFailed, isTrue);
    expect(h.player.playing, isFalse);

    h.platform.failLoad = false;
    for (final fake in h.platform.players.values) {
      fake.failLoad = false;
    }
    await h.player.retryLive();
    await pumpEventQueue();

    expect(h.player.liveStatus, LivePlaybackStatus.playing);
    expect(h.player.liveFailed, isFalse);
    expect(h.platform.loadRequests, hasLength(2));
    expect(h.fake.sequence.single.uri, 'https://cdn.example/live.m3u8');
  });

  test('a stalled live connection fails after the connect timeout', () async {
    await h.dispose();
    h = _Harness(liveConnectTimeout: const Duration(milliseconds: 25));
    h.platform.hangLoad = true;
    unawaited(h.player.playLive(_live()));
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.connecting);

    await Future<void>.delayed(const Duration(milliseconds: 80));
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.failed);

    h.platform.hangLoad = false;
    if (h.platform.players.isNotEmpty) h.fake.hangLoad = false;
    await h.player.retryLive();
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);
  });

  test('stopping live returns to the paused recording and resumes it', () async {
    await h.player.playQueue([_episode(1), _episode(2)], 0);
    await pumpEventQueue();
    await h.player.playLive(_live());
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);

    await h.player.stopLive();
    await pumpEventQueue();

    expect(h.player.liveEpisode, isNull);
    expect(h.player.liveStatus, LivePlaybackStatus.idle);
    expect(h.player.current?.id, 1);
    expect(h.player.playing, isFalse);
    expect(h.player.queue.map((episode) => episode.id), [1, 2]);

    await h.player.toggle();
    await pumpEventQueue();
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
    final source = h.platform.loadRequests.last.audioSourceMessage as ConcatenatingAudioSourceMessage;
    expect(source.children, hasLength(2));
  });

  test('tapping the active live stream again stops it', () async {
    final live = _live();
    await h.player.playLive(live);
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);

    await h.player.playLive(live);
    await pumpEventQueue();
    expect(h.player.liveEpisode, isNull);
    expect(h.player.liveStatus, LivePlaybackStatus.idle);
  });

  test('an external pause while live stops the stream', () async {
    await h.player.playQueue([_episode(1)], 0);
    await pumpEventQueue();
    await h.player.playLive(_live());
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);

    h.fake.emitPlaying(false);
    await pumpEventQueue();

    expect(h.player.liveEpisode, isNull);
    expect(h.player.liveStatus, LivePlaybackStatus.idle);
    expect(h.player.current?.id, 1);
    expect(h.player.playing, isFalse);
  });

  test('a live stream that completes stops live playback', () async {
    await h.player.playLive(_live());
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);

    h.fake.emitCompleted();
    await pumpEventQueue();

    expect(h.player.liveEpisode, isNull);
    expect(h.player.liveStatus, LivePlaybackStatus.idle);
  });

  test('a mid-stream error fails live and retry recovers', () async {
    await h.player.playLive(_live());
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);

    h.fake.emitError(2);
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.failed);
    expect(h.player.liveEpisode, isNotNull);

    await h.player.retryLive();
    await pumpEventQueue();
    expect(h.player.liveStatus, LivePlaybackStatus.playing);
  });

  test('starting a recording while live ends the live stream first', () async {
    await h.player.playLive(_live());
    await pumpEventQueue();

    await h.player.playQueue([_episode(3)], 0);
    await pumpEventQueue();

    expect(h.player.liveEpisode, isNull);
    expect(h.player.current?.id, 3);
    expect(h.player.playing, isTrue);
    expect(h.engine.playing, isTrue);
  });

  test('refreshing live metadata keeps the stream and status', () async {
    final live = _live();
    await h.player.playLive(live);
    await pumpEventQueue();

    h.player.updateLiveEpisode(live.copyWith(title: '更新后的直播'));
    expect(h.player.liveEpisode?.title, '更新后的直播');
    expect(h.player.liveStatus, LivePlaybackStatus.playing);
  });
}
