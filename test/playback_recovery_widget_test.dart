import 'dart:convert';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

Episode _episode(int id, String title, {String? audioUrl}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 0,
      audioUrl: audioUrl ?? 'https://cdn.example/$id.m4a',
    );

http.Client _client(int nowMs) {
  return MockClient((request) async {
    if (request.url.toString() == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: _jsonHeaders);
    }
    return http.Response(
      jsonEncode({
        'generatedAt': nowMs,
        'albums': [
          {
            'id': 5,
            'name': '资讯充电站',
            'imageUrl': '',
            'category': 'news',
            'latestEpisode': {
              'id': 11,
              'title': '早间新闻',
              'albumId': 5,
              'albumName': '资讯充电站',
              'albumPic': '',
              'host': '',
              'duration': 60000,
              'onlineTime': nowMs,
              'audioUrl': 'https://cdn.example/a.m4a',
            },
          },
        ],
      }),
      200,
      headers: _jsonHeaders,
    );
  });
}

Widget _miniHost(RadioPlayer player, {VoidCallback? onToggle, ValueChanged<Duration>? onSeek}) {
  return MaterialApp(
    locale: nioLocale,
    supportedLocales: nioSupportedLocales,
    localizationsDelegates: nioLocalizationsDelegates,
    theme: nioTheme(Brightness.light),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: player,
        builder: (context, _) => MiniPlayerBar(
          player: player,
          onToggle: onToggle ?? () {},
          onSeek: onSeek ?? (_) {},
          onOpenQueue: () {},
        ),
      ),
    ),
  );
}

Widget _sheetHost({
  required RadioPlayer player,
  Future<void> Function(int id)? onRemove,
  ValueChanged<Episode>? onPlayNext,
}) {
  return MaterialApp(
    locale: nioLocale,
    supportedLocales: nioSupportedLocales,
    localizationsDelegates: nioLocalizationsDelegates,
    theme: nioTheme(Brightness.light),
    home: Scaffold(
      body: QueueSheet(
        player: player,
        later: const [],
        tab: 'queue',
        sleepLabel: null,
        onTab: (_) {},
        onPlay: (_) {},
        onPlayLater: (_) {},
        onRemove: onRemove ?? (_) async {},
        onPlayNext: onPlayNext ?? (_) {},
        onRemoveLater: (_) {},
        onSleepMinutes: (_) {},
        onSleepEpisodeEnd: () {},
        onClearSleep: () {},
        onClose: () {},
      ),
    ),
  );
}

/// Drives the replay label without just_audio's streams, which do not complete
/// under the widget tester's fake async clock.
class _EndedStubPlayer extends RadioPlayer {
  _EndedStubPlayer() : super(skipAudio: true);

  @override
  bool get ended => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('MiniPlayerBar error retry', () {
    testWidgets('error row shows 重试 in a live region and retry clears the error', (tester) async {
      final handle = tester.ensureSemantics();
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(1, '早间新闻')],
        index: 0,
        history: const [],
        position: const Duration(seconds: 20),
        duration: const Duration(minutes: 1),
      );
      player.error = '音频加载失败，请检查网络后重试';

      await tester.pumpWidget(_miniHost(player));
      await tester.pump();

      expect(find.text('音频加载失败，请检查网络后重试'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);

      final liveRegion = find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.liveRegion == true);
      expect(liveRegion, findsOneWidget);
      expect(tester.getSemantics(liveRegion).flagsCollection.isLiveRegion, isTrue);

      await tester.tap(find.widgetWithText(TextButton, '重试'));
      await tester.pump();

      expect(player.error, isNull);
      expect(player.playing, isTrue);
      expect(find.text('音频加载失败，请检查网络后重试'), findsNothing);
      expect(find.widgetWithText(TextButton, '重试'), findsNothing);
      handle.dispose();
    });

    testWidgets('play and seek are disabled when the current episode has no audio', (tester) async {
      final handle = tester.ensureSemantics();
      final player = RadioPlayer(skipAudio: true);
      player.restore(queue: [_episode(1, '无音源', audioUrl: '')], index: 0, history: const []);

      await tester.pumpWidget(_miniHost(player));
      await tester.pump();

      final playButton = tester.widget<IconButton>(
        find.ancestor(of: find.byIcon(Icons.play_arrow), matching: find.byType(IconButton)),
      );
      expect(playButton.onPressed, isNull);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      expect(tester.getSemantics(find.byType(Slider)).getSemanticsData().hasAction(SemanticsAction.increase), isFalse);
      handle.dispose();
    });

    testWidgets('the toggle button becomes 重播 after the queue ends', (tester) async {
      var toggles = 0;
      final player = _EndedStubPlayer();
      player.restore(
        queue: [_episode(1, '早间新闻')],
        index: 0,
        history: const [],
        position: const Duration(minutes: 1),
        duration: const Duration(minutes: 1),
      );

      await tester.pumpWidget(_miniHost(player, onToggle: () => toggles++));
      await tester.pump();

      expect(find.byTooltip('重播'), findsOneWidget);
      expect(find.byIcon(Icons.replay), findsOneWidget);
      expect(find.byTooltip('暂停'), findsNothing);
      expect(find.byTooltip('播放'), findsNothing);

      await tester.tap(find.byTooltip('重播'));
      await tester.pump();
      expect(toggles, 1);
    });

    testWidgets('home recommendation button becomes 重播 after the queue ends', (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final player = _EndedStubPlayer();
      player.restore(
        queue: [_episode(11, '早间新闻')],
        index: 0,
        history: const [],
        position: const Duration(minutes: 1),
        duration: const Duration(minutes: 1),
      );

      await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilledButton, '重播'), findsOneWidget);
      expect(find.descendant(of: find.byType(FilledButton), matching: find.byIcon(Icons.replay)), findsOneWidget);
      expect(find.text('继续播放'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, '重播'));
      await tester.pumpAndSettle();
      expect(player.playing, isTrue);
    });
  });

  group('QueueSheet current row menu', () {
    testWidgets('current row keeps the music icon and a menu with 下一首播放 disabled', (tester) async {
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(1, '队列节目1'), _episode(2, '队列节目2')],
        index: 0,
        history: const [],
      );
      final removed = <int>[];
      final playedNext = <Episode>[];

      await tester.pumpWidget(
        _sheetHost(player: player, onRemove: (id) async => removed.add(id), onPlayNext: playedNext.add),
      );
      await tester.pumpAndSettle();

      final palette = NioPalette(Brightness.light);
      final music = tester.widget<Icon>(find.byIcon(Icons.music_note));
      expect(music.size, 18);
      expect(music.color, palette.tealDark);
      expect(find.byIcon(Icons.more_horiz), findsNWidgets(2));

      await tester.tap(find.byTooltip('管理 队列节目1'));
      await tester.pumpAndSettle();

      final nextItem = tester.widget<PopupMenuItem<String>>(
        find.ancestor(of: find.text('下一首播放'), matching: find.byType(PopupMenuItem<String>)),
      );
      expect(nextItem.enabled, isFalse);
      final removeItem = tester.widget<PopupMenuItem<String>>(
        find.ancestor(of: find.text('移出列表'), matching: find.byType(PopupMenuItem<String>)),
      );
      expect(removeItem.enabled, isTrue);

      expect(playedNext, isEmpty);

      await tester.tap(find.text('移出列表'));
      await tester.pumpAndSettle();
      expect(removed, [1]);
    });
  });

  group('queue removal undo', () {
    testWidgets('paused removal shows a floating 撤销 SnackBar and undo restores the current item', (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(1, '第一集'), _episode(2, '第二集'), _episode(3, '第三集')],
        index: 0,
        history: const [],
      );
      await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('打开播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理 第一集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出列表'));
      await tester.pumpAndSettle();

      expect(player.queue.map((episode) => episode.id), [2, 3]);
      expect(player.index, 0);
      expect(player.current?.id, 2);
      expect(player.playing, isFalse);
      expect(player.history, isEmpty);
      expect(find.byKey(const Key('queue-sheet')), findsOneWidget);

      expect(find.byKey(const Key('queue-removal-notice')), findsOneWidget);
      expect(find.text('已从播放列表移除：第一集'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(player.queue.map((episode) => episode.id), [1, 2, 3]);
      expect(player.index, 0);
      expect(player.current?.id, 1);
      expect(player.playing, isFalse);
      expect(player.history, isEmpty);
      expect(find.byKey(const Key('queue-sheet')), findsOneWidget);
      expect(find.text('撤销'), findsNothing);
    });

    testWidgets('playing removal keeps playing and undo resumes the removed episode', (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(1, '第一集'), _episode(2, '第二集')],
        index: 0,
        history: const [],
      );
      await player.toggle();
      expect(player.playing, isTrue);

      await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('打开播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理 第一集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出列表'));
      await tester.pumpAndSettle();

      expect(player.queue.map((episode) => episode.id), [2]);
      expect(player.index, 0);
      expect(player.current?.id, 2);
      expect(player.playing, isTrue);
      expect(player.history.map((episode) => episode.id), [2]);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(player.queue.map((episode) => episode.id), [1, 2]);
      expect(player.index, 0);
      expect(player.current?.id, 1);
      expect(player.playing, isTrue);
      expect(player.history, isEmpty);
    });

    testWidgets('undo re-inserts a removed non-current item at its original position', (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(1, '第一集'), _episode(2, '第二集'), _episode(3, '第三集')],
        index: 0,
        history: const [],
      );
      await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('打开播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理 第三集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出列表'));
      await tester.pumpAndSettle();

      expect(player.queue.map((episode) => episode.id), [1, 2]);
      expect(player.current?.id, 1);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(player.queue.map((episode) => episode.id), [1, 2, 3]);
      expect(player.index, 0);
      expect(player.current?.id, 1);
      expect(player.playing, isFalse);
    });

    testWidgets('removal notice leaves queue rows tappable and dismisses itself', (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(1, '第一集'), _episode(2, '第二集'), _episode(3, '第三集')],
        index: 0,
        history: const [],
      );
      await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('打开播放列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('管理 第三集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出列表'));
      await tester.pumpAndSettle();
      expect(find.text('已从播放列表移除：第三集'), findsOneWidget);

      // The notice must not block rows near the bottom of the sheet.
      await tester.tap(find.text('第二集'));
      await tester.pumpAndSettle();
      expect(player.current?.id, 2);

      // The notice times out on its own instead of waiting for 撤销.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('已从播放列表移除：第三集'), findsNothing);
    });
  });
}
