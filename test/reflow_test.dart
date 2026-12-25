import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

const _album = Album(id: 5, name: '资讯充电站', imageUrl: '', episodeCount: 42, evergreen: false);

Episode _episode(int id, String title) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 0,
      audioUrl: 'https://cdn.example/a.m4a',
    );

List<Episode> _episodes(int count) => [for (var i = 0; i < count; i++) _episode(i + 1, '节目$i')];

Widget _host(Widget content, {required double width, required double textScale}) {
  return MaterialApp(
    theme: nioTheme(Brightness.light),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        size: Size(width, 800),
        textScaler: TextScaler.linear(textScale),
        padding: EdgeInsets.zero,
        viewPadding: EdgeInsets.zero,
      ),
      child: child!,
    ),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: width, height: 800, child: content),
      ),
    ),
  );
}

http.Client _mockClient(int nowMs) {
  return MockClient((request) async {
    final url = request.url.toString();
    if (url == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (url == albumListUrl) {
      return http.Response(
        jsonEncode({
          'result': {'haveNext': 0, 'dataList': []},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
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
            'episodeCount': 42,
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

NioApi _albumApi() => NioApi(client: _mockClient(DateTime.now().millisecondsSinceEpoch));

AlbumView _albumView({Album album = _album}) {
  return AlbumView(
    api: _albumApi(),
    album: album,
    favorited: false,
    onBack: () {},
    onPlay: (_, _) {},
    onAddLater: (episode) => LaterAddResult(added: true, items: [episode]),
    onToggleFavorite: () {},
  );
}

HomeScreen _homeScreen(RadioPlayer player, List<Episode> episodes) {
  return HomeScreen(
    home: HomeSelection(heading: '今日更新', episodes: episodes),
    player: player,
    stale: false,
    refreshing: false,
    error: null,
    onRetry: () async {},
    onPlay: (_) {},
    onPlayAll: () {},
    onResume: () {},
    updatesCount: 0,
    onOpenFavorites: () {},
    onOpenAlbums: () {},
  );
}

TopBar _homeTopBar(double width) {
  return TopBar(
    background: NioColors.lightAqua,
    leading: IconCircleButton(icon: Icons.menu, tooltip: '全部专辑', onPressed: () {}),
    title: const Text(
      'NIO Radio',
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: NioColors.lightInk),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (width >= 360)
          TextButton(
            onPressed: () {},
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 9.6, vertical: 6.4),
              textStyle: const TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600),
            ),
            child: const Text('▶ 继续播放'),
          ),
        IconCircleButton(
          icon: Icons.favorite_border,
          tooltip: '专辑收藏',
          size: 22,
          showBadge: true,
          onPressed: () {},
        ),
      ],
    ),
  );
}

SearchView _searchView(Catalog catalog, {String query = ''}) {
  return SearchView(
    catalog: catalog,
    query: query,
    favoriteIds: const [],
    onBack: () {},
    onQuery: (_) {},
    onOpenAlbum: (_) {},
    onToggleFavorite: (_) {},
  );
}

Catalog _catalog() {
  return const Catalog(
    generatedAt: 0,
    albums: [
      Album(id: 5, name: '资讯充电站', imageUrl: '', category: 'news', evergreen: false),
      Album(id: 11, name: '乐行记', imageUrl: '', category: 'audio', evergreen: false),
    ],
  );
}

RenderParagraph _paragraph(WidgetTester tester, String text) {
  return tester.renderObject<RenderParagraph>(find.text(text).first);
}

const _scales = [1.3, 1.5, 2.0];
const _widths = [320.0, 360.0, 430.0];

void main() {
  for (final scale in _scales) {
    for (final width in _widths) {
      final at = '@${scale}x/${width.toInt()}dp';

      testWidgets('album top bar reflows without overflow $at', (tester) async {
        await tester.pumpWidget(_host(_albumView(), width: width, textScale: scale));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final title = _paragraph(tester, '资讯充电站');
        expect(title.maxLines, 1);
        expect(title.softWrap, isFalse);
        expect(title.overflow, TextOverflow.ellipsis);
        final showCount = TextScaler.linear(scale).scale(14) <= 18.2 + 0.01;
        expect(find.text('42 集'), showCount ? findsOneWidget : findsNothing);
        final barHeight = tester.getSize(find.byType(TopBar)).height;
        expect(barHeight, greaterThanOrEqualTo(56));
        if (scale == 1.3 || scale == 2.0) {
          expect(barHeight, greaterThan(56));
        }
      });

      testWidgets('home top bar with continue play reflows without overflow $at', (tester) async {
        await tester.pumpWidget(_host(_homeTopBar(width), width: width, textScale: scale));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final title = _paragraph(tester, 'NIO Radio');
        expect(title.maxLines, 1);
        expect(title.softWrap, isFalse);
        expect(title.overflow, TextOverflow.ellipsis);
        final continueFinder = find.widgetWithText(TextButton, '▶ 继续播放');
        expect(continueFinder, width < 360 ? findsNothing : findsOneWidget);
        if (width >= 360) {
          final style = tester.widget<TextButton>(continueFinder).style!;
          expect(style.minimumSize!.resolve({}), const Size(0, 44));
          expect(style.textStyle!.resolve({})!.fontSize, 12.5);
          expect(style.textStyle!.resolve({})!.fontWeight, FontWeight.w600);
          final rich = tester.widget<RichText>(find.descendant(of: continueFinder, matching: find.byType(RichText)));
          expect(rich.text.style?.color, NioColors.lightTealDark);
        }
        expect(tester.getSize(find.byType(TopBar)).height, greaterThanOrEqualTo(56));
      });

      testWidgets('search view reflows without overflow $at', (tester) async {
        await tester.pumpWidget(_host(_searchView(_catalog()), width: width, textScale: scale));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('搜索专辑'), findsOneWidget);
        expect(tester.widget<Icon>(find.byIcon(Icons.search)).size, 18);
        final fieldHeight = tester.getSize(find.byType(TextField)).height;
        expect(fieldHeight, greaterThanOrEqualTo(48));
        if (scale == 2.0) expect(fieldHeight, greaterThan(48));
      });
    }
  }

  for (final width in [320.0, 360.0]) {
    testWidgets('home hides continue play below 360dp (${width.toInt()}dp)', (tester) async {
      final episodes = _episodes(10);
      final player = RadioPlayer(skipAudio: true)..restore(queue: [episodes.first], index: 0, history: const []);
      await tester.pumpWidget(_host(_homeScreen(player, episodes), width: width, textScale: 2.0));
      await tester.pumpAndSettle();

      await tester.fling(find.byType(CustomScrollView), const Offset(0, -1200), 2000);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final continueFinder = find.widgetWithText(TextButton, '▶ 继续播放', skipOffstage: false);
      expect(continueFinder, width < 360 ? findsNothing : findsOneWidget);
      if (width >= 360) {
        final style = tester.widget<TextButton>(continueFinder).style!;
        expect(style.minimumSize!.resolve({}), const Size(0, 44));
        expect(style.textStyle!.resolve({})!.fontSize, 12.5);
        expect(style.textStyle!.resolve({})!.fontWeight, FontWeight.w600);
      }
    });
  }

  testWidgets('long album title ellipsizes at 320dp and 200% instead of overflowing', (tester) async {
    const longAlbum = Album(
      id: 5,
      name: '这是一个名字非常非常长的资讯充电站专辑用来验证顶栏标题在两百百分比字号下不会溢出',
      imageUrl: '',
      episodeCount: 128,
      evergreen: false,
    );
    await tester.pumpWidget(_host(_albumView(album: longAlbum), width: 320, textScale: 2.0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final title = _paragraph(tester, longAlbum.name);
    expect(title.maxLines, 1);
    expect(title.softWrap, isFalse);
    expect(title.overflow, TextOverflow.ellipsis);
    expect(title.didExceedMaxLines, isTrue);
    expect(find.text('128 集'), findsNothing);
  });

  testWidgets('SearchField is a capsule with a 44dp minimum and 18dp search icon', (tester) async {
    await tester.pumpWidget(_host(
      const Padding(padding: EdgeInsets.symmetric(horizontal: 20), child: SearchField(value: '', onChanged: _noop)),
      width: 360,
      textScale: 1.0,
    ));
    final container = tester.widget<Container>(find.descendant(of: find.byType(SearchField), matching: find.byType(Container)));
    final decoration = container.decoration! as BoxDecoration;
    expect(decoration.color, NioColors.lightSurfaceSoft);
    expect(decoration.borderRadius, BorderRadius.circular(999));
    expect(container.padding, const EdgeInsets.symmetric(horizontal: 12));
    expect(container.constraints!.minHeight, greaterThanOrEqualTo(44));
    expect(tester.widget<Icon>(find.byIcon(Icons.search)).size, 18);
    expect(tester.getSize(find.byType(TextField)).height, greaterThanOrEqualTo(48));
  });

  testWidgets('search view clear button uses a 20dp icon', (tester) async {
    await tester.pumpWidget(_host(_searchView(_catalog(), query: '资讯'), width: 360, textScale: 1.0));
    await tester.pumpAndSettle();
    expect(find.byTooltip('清空搜索'), findsOneWidget);
    expect(IconTheme.of(tester.element(find.byIcon(Icons.close))).size, 20);
  });

  testWidgets('320dp at 200% text scale reflows every screen without overflow', (tester) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final player = RadioPlayer(skipAudio: true)
      ..restore(queue: [_episode(11, '早间新闻')], index: 0, history: [_episode(11, '早间新闻')]);
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _mockClient(nowMs)), player: player));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('今日推荐'), findsOneWidget);

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('专辑收藏'), findsWidgets);
    await tester.tap(find.text('去全部专辑看看'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlbumsScreen), findsOneWidget);

    await tester.tap(find.text('资讯充电站').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlbumView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlbumsScreen), findsOneWidget);

    // Albums was opened from the favorites empty state, so back returns there first.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SearchView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);

    await tester.tap(find.byTooltip('打开播放列表'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('queue-sheet')), findsOneWidget);
  });
}

void _noop(String _) {}
