import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/library.dart';
import 'package:nio_radio/platform_actions.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const show = Episode(
  id: 1,
  title: '深夜电台',
  albumId: 8,
  albumName: '音乐',
  albumPic: '',
  host: '主播',
  durationMs: 180000,
  onlineTime: 1,
  audioUrl: 'https://example.com/a',
);

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('switching recordings preserves independent progress and saves speed and bookmarks', () async {
    final player = RadioPlayer(skipAudio: true);
    addTearDown(player.dispose);
    player.library.restore(prefs);
    await player.playEpisode(show);
    await player.seek(const Duration(seconds: 60));
    await player.setSpeed(1.5);
    player.library.toggle(show);
    await player.playEpisode(show.copyWith(id: 2));
    expect(player.position, Duration.zero);
    await player.playEpisode(show);
    expect(player.position.inSeconds, 60);
    final restored = EpisodeLibrary()..restore(prefs);
    expect(restored.saved.single.id, 1);
    expect(restored.speed, 1.5);
    expect(restored.progress(1)?.percent, 33);
    for (final mode in ['live', 'loop-one', 'upcoming']) {
      restored.recordProgress(
        show.copyWith(playbackMode: mode),
        Duration.zero,
        Duration.zero,
        done: true,
      );
    }
    expect(restored.progress(1)?.done, false);
  });

  test('listening time splits at Beijing midnight', () {
    final library = EpisodeLibrary()..restore(prefs);
    library.record(
      show,
      DateTime.utc(2026, 1, 1, 16, 0, 5).millisecondsSinceEpoch,
      15000,
    );
    expect(storedMap(prefs, 'listening.2026-01-01')['periods']['深夜'], 10000);
    expect(
      storedMap(prefs, 'listening.2026-01-02')['episodes']['1']['ms'],
      5000,
    );
  });

  testWidgets('preview sends exact calendar times and cannot play', (
    tester,
  ) async {
    MethodCall? sent;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(actions, (call) async {
      sent = call;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(actions, null));
    final preview = show.copyWith(
      playbackMode: 'upcoming',
      liveStartTime: 1800000000000,
      liveDuration: 60000,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodeRow(
            episode: preview,
            onPlay: () => fail('preview played'),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('加入日历'));
    expect(sent?.method, 'calendar');
    expect(sent?.arguments['end'], 1800000060000);
    expect(find.textContaining('北京时间'), findsOneWidget);
  });
}
