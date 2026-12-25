import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:nio_radio/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Episode _episode(int id, String title, {int durationMs = 60000}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: durationMs,
      onlineTime: 0,
      audioUrl: 'https://cdn.example/a.m4a',
    );

List<Episode> _episodes(int count) => [for (var i = 0; i < count; i++) _episode(i + 1, '队列节目${i + 1}')];

http.Client _client(int nowMs) {
  return MockClient((request) async {
    if (request.url.toString() == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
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
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

Widget _sheetHost({
  required RadioPlayer player,
  List<Episode> later = const [],
  double bottomInset = 0,
  double textScale = 1.0,
  Brightness brightness = Brightness.light,
  Size size = const Size(800, 600),
  TabChanged? onTab,
  Future<void> Function(int id)? onRemove,
  ValueChanged<Episode>? onPlayNext,
}) {
  return MaterialApp(
    locale: nioLocale,
    supportedLocales: nioSupportedLocales,
    localizationsDelegates: nioLocalizationsDelegates,
    theme: nioTheme(brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        size: size,
        padding: EdgeInsets.only(bottom: bottomInset),
        viewPadding: EdgeInsets.only(bottom: bottomInset),
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: Scaffold(
      body: QueueSheet(
        player: player,
        later: later,
        tab: 'queue',
        sleepLabel: null,
        onTab: onTab ?? (_) {},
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('empty queue sheet shrinks to its content instead of filling the cap', (tester) async {
    await tester.pumpWidget(_sheetHost(player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    final size = tester.getSize(find.byKey(const Key('queue-sheet')));
    expect(size.width, 430);
    expect(size.height, lessThan(400));
    expect(find.text('播放列表是空的'), findsOneWidget);
  });

  testWidgets('populated queue sheet caps at 78% of the screen height', (tester) async {
    final player = RadioPlayer(skipAudio: true);
    player.restore(queue: _episodes(20), index: 0, history: const []);
    await tester.pumpWidget(_sheetHost(player: player, size: const Size(800, 700)));
    await tester.pumpAndSettle();

    final size = tester.getSize(find.byKey(const Key('queue-sheet')));
    expect(size.width, 430);
    expect(size.height, closeTo(700 * 0.78, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('queue sheet caps at 720dp on tall screens', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final player = RadioPlayer(skipAudio: true);
    player.restore(queue: _episodes(40), index: 0, history: const []);
    await tester.pumpWidget(_sheetHost(player: player, size: const Size(800, 1200)));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byKey(const Key('queue-sheet'))).height, 720);
  });

  for (final inset in [0.0, 24.0, 48.0]) {
    testWidgets('queue sheet bottom padding respects the safe inset $inset', (tester) async {
      await tester.pumpWidget(_sheetHost(player: RadioPlayer(skipAudio: true), bottomInset: inset));
      await tester.pumpAndSettle();

      final padding = tester.widget<Padding>(find.byKey(const Key('queue-sheet-padding'))).padding.resolve(TextDirection.ltr);
      expect(padding, EdgeInsets.fromLTRB(20, 12, 20, inset > 16 ? inset : 16));
    });
  }

  testWidgets('queue sheet adds the web shadow, 24.8/w650 title and 56x4.8 handle', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_sheetHost(player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    final sheet = tester.widget<Container>(find.byKey(const Key('queue-sheet')));
    final decoration = sheet.decoration! as BoxDecoration;
    final shadow = decoration.boxShadow!.single;
    expect(shadow.color, const Color(0x24091C2F));
    expect(shadow.offset, const Offset(0, -10));
    expect(shadow.blurRadius, 40);
    expect(sheet.constraints!.maxWidth, 430);
    expect(sheet.constraints!.maxHeight, 468);

    final material = tester.widget<Material>(find.descendant(of: find.byKey(const Key('queue-sheet')), matching: find.byType(Material)).first);
    expect(material.elevation, 0);

    final title = tester.widget<Text>(find.descendant(of: find.byKey(const Key('queue-sheet')), matching: find.text('播放列表')).first);
    expect(title.style!.fontSize, 24.8);
    expect(title.style!.fontWeight, const FontWeight(650));

    final handleBox = find.byKey(const Key('queue-sheet-handle'));
    expect(tester.getSize(handleBox), const Size(56, 4.8));
    expect((tester.widget<Container>(handleBox).decoration! as BoxDecoration).borderRadius, BorderRadius.circular(999));
    final handlePadding = tester.widget<Padding>(find.ancestor(of: handleBox, matching: find.byType(Padding)).first);
    expect(handlePadding.padding, const EdgeInsets.only(bottom: 16));
    expect(tester.getSemantics(handleBox).label, '向下拖动关闭播放列表');
    handle.dispose();
  });

  testWidgets('queue sheet uses the dark shadow in dark mode', (tester) async {
    await tester.pumpWidget(_sheetHost(player: RadioPlayer(skipAudio: true), brightness: Brightness.dark));
    await tester.pumpAndSettle();
    final sheet = tester.widget<Container>(find.byKey(const Key('queue-sheet')));
    expect((sheet.decoration! as BoxDecoration).boxShadow!.single.color, const Color(0x66000000));
  });

  testWidgets('queue tabs show label, count, selected underline and bottom divider', (tester) async {
    final player = RadioPlayer(skipAudio: true);
    final queue = _episodes(2);
    player.restore(queue: queue, index: 0, history: [queue.first], position: Duration.zero);
    await tester.pumpWidget(_sheetHost(player: player, later: [_episode(90, '稍后节目')]));
    await tester.pumpAndSettle();

    final palette = NioPalette(Brightness.light);
    final tabsBox = tester.widget<Container>(find.byKey(const Key('queue-tabs')));
    final border = (tabsBox.decoration! as BoxDecoration).border! as Border;
    expect(border.bottom.color, palette.line);

    Finder inTab(String id, Finder matching) => find.descendant(of: find.byKey(Key('queue-tab-$id')), matching: matching);

    final selectedLabel = tester.widget<Text>(inTab('queue', find.text('播放列表')));
    expect(selectedLabel.style!.fontSize, 14.7);
    expect(selectedLabel.style!.fontWeight, const FontWeight(650));
    expect(selectedLabel.style!.color, palette.ink);
    final selectedCount = tester.widget<Text>(inTab('queue', find.text('2')));
    expect(selectedCount.style!.fontSize, 12);
    expect(selectedCount.style!.color, palette.ink);

    final indicator = inTab('queue', find.byType(Container));
    expect(indicator, findsOneWidget);
    expect(tester.getSize(indicator).height, 2.88);
    expect(tester.widget<Container>(indicator).color, palette.teal);

    final historyLabel = tester.widget<Text>(inTab('history', find.text('最近听过')));
    expect(historyLabel.style!.fontWeight, FontWeight.w500);
    expect(historyLabel.style!.color, palette.muted);
    expect(inTab('history', find.text('1')), findsOneWidget);
    expect(inTab('history', find.byType(Container)), findsNothing);
    expect(inTab('later', find.text('1')), findsOneWidget);

    for (final id in ['queue', 'history', 'later']) {
      expect(tester.getSize(find.byKey(Key('queue-tab-$id'))).height, greaterThanOrEqualTo(44));
    }
  });

  testWidgets('queue rows match episode density and keep menu/remove behaviors', (tester) async {
    final player = RadioPlayer(skipAudio: true);
    final queue = _episodes(2);
    final removed = <int>[];
    final playedNext = <Episode>[];
    String? nextTab;
    player.restore(queue: queue, index: 0, history: const []);
    await tester.pumpWidget(
      _sheetHost(
        player: player,
        onTab: (tab) => nextTab = tab,
        onRemove: (id) async => removed.add(id),
        onPlayNext: playedNext.add,
      ),
    );
    await tester.pumpAndSettle();

    final palette = NioPalette(Brightness.light);
    final rows = find.descendant(of: find.byType(ListView), matching: find.byType(Container))
        .evaluate()
        .map((e) => e.widget)
        .whereType<Container>()
        .where((c) => (c.constraints?.minHeight ?? 0) == 92)
        .toList();
    expect(rows, hasLength(2));
    expect(rows.first.padding, const EdgeInsets.symmetric(vertical: 12));

    final art = tester.widget<Artwork>(find.byType(Artwork).first);
    expect(art.width, 68);
    expect(art.height, 68);
    expect(tester.getSize(find.byType(Artwork).first), const Size(68, 68));
    expect(find.byType(ListTile), findsNothing);

    final activeTitle = tester.widget<Text>(find.text('队列节目1'));
    expect(activeTitle.maxLines, 2);
    expect(activeTitle.style!.fontSize, 15.2);
    expect(activeTitle.style!.color, palette.tealDark);
    final music = tester.widget<Icon>(find.byIcon(Icons.music_note));
    expect(music.size, 18);
    expect(music.color, palette.tealDark);

    final otherTitle = tester.widget<Text>(find.text('队列节目2'));
    expect(otherTitle.style!.color, palette.ink);
    final meta = tester.widget<Text>(find.text('资讯充电站 · 1:00').last);
    expect(meta.style!.fontSize, 12.5);
    expect(meta.style!.color, palette.muted);

    // Both rows expose the management menu (the current row keeps its music icon too).
    final menuIcons = tester.widgetList<Icon>(find.byIcon(Icons.more_horiz)).toList();
    expect(menuIcons, hasLength(2));
    expect(menuIcons.every((icon) => icon.size == 20), isTrue);
    await tester.tap(find.byTooltip('管理 队列节目2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一首播放'));
    await tester.pumpAndSettle();
    expect(playedNext.map((e) => e.id), [2]);

    await tester.tap(find.byTooltip('管理 队列节目2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出列表'));
    await tester.pumpAndSettle();
    expect(removed, [2]);

    await tester.tap(find.byKey(const Key('queue-tab-later')));
    await tester.pump();
    expect(nextTab, 'later');
  });

  testWidgets('later and history empty states still render', (tester) async {
    await tester.pumpWidget(_sheetHost(player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();
    expect(find.text('播放列表是空的'), findsOneWidget);
    await tester.tap(find.byKey(const Key('queue-tab-history')));
    await tester.pump();
    expect(find.text('还没有听过的节目'), findsOneWidget);
    await tester.tap(find.byKey(const Key('queue-tab-later')));
    await tester.pump();
    expect(find.text('稍后播放是空的'), findsOneWidget);
  });

  for (final count in [0, 3]) {
    testWidgets('queue sheet reflows at 320dp and 200% text scale ($count items)', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final player = RadioPlayer(skipAudio: true);
      if (count > 0) player.restore(queue: _episodes(count), index: 0, history: const []);
      await tester.pumpWidget(
        _sheetHost(player: player, size: const Size(320, 568), textScale: 2.0),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const Key('queue-sheet'))).width, 320);
    });
  }

  testWidgets('queue sheet drag-to-close still dismisses the modal', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final player = RadioPlayer(skipAudio: true);
    player.restore(queue: [_episode(11, '早间新闻')], index: 0, history: const []);
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开播放列表'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('queue-sheet')), findsOneWidget);

    await tester.drag(find.text('播放列表').first, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('queue-sheet')), findsNothing);
  });

  testWidgets('queue modal route shrinks to the visible sheet and backdrop tap dismisses it', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final player = RadioPlayer(skipAudio: true);
    player.restore(queue: [_episode(11, '早间新闻')], index: 0, history: const []);
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: player));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('打开播放列表'));
    await tester.pumpAndSettle();
    final sheetBox = tester.getRect(find.byKey(const Key('queue-sheet')));
    final modalBox = tester.getRect(find.byType(BottomSheet));
    expect(modalBox.height, closeTo(sheetBox.height, 0.5));
    expect(modalBox.height, lessThan(600));

    await tester.tapAt(Offset(modalBox.center.dx, modalBox.top - 20));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('queue-sheet')), findsNothing);
  });

  testWidgets('empty queue sheet shrinks inside a real modal route and dismisses from the backdrop', (tester) async {
    final player = RadioPlayer(skipAudio: true);
    await tester.pumpWidget(
      MaterialApp(
        locale: nioLocale,
        supportedLocales: nioSupportedLocales,
        localizationsDelegates: nioLocalizationsDelegates,
        theme: nioTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  barrierColor: NioColors.scrim,
                  barrierLabel: '关闭播放列表',
                  builder: (context) => QueueSheet(
                    player: player,
                    later: const [],
                    tab: 'queue',
                    sleepLabel: null,
                    onTab: (_) {},
                    onPlay: (_) {},
                    onPlayLater: (_) {},
                    onRemove: (_) async {},
                    onPlayNext: (_) {},
                    onRemoveLater: (_) {},
                    onSleepMinutes: (_) {},
                    onSleepEpisodeEnd: () {},
                    onClearSleep: () {},
                    onClose: () => Navigator.pop(context),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    final sheetBox = tester.getRect(find.byKey(const Key('queue-sheet')));
    final modalBox = tester.getRect(find.byType(BottomSheet));
    expect(modalBox.height, closeTo(sheetBox.height, 0.5));
    expect(modalBox.height, lessThan(400));

    await tester.tapAt(Offset(modalBox.center.dx, modalBox.top - 20));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('queue-sheet')), findsNothing);
  });
}

typedef TabChanged = void Function(String tab);
