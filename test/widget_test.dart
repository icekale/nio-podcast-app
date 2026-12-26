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

http.Client _catalogOnlyClient(int nowMs) {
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('home matches web copy and plays into mini player', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final client = MockClient((request) async {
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
            {
              'id': 11,
              'name': '乐行记',
              'imageUrl': '',
              'category': 'audio',
              'latestEpisode': {
                'id': 12,
                'title': '路上',
                'albumId': 11,
                'albumName': '乐行记',
                'albumPic': '',
                'host': '',
                'duration': 120000,
                'onlineTime': nowMs,
                'audioUrl': 'https://cdn.example/b.m4a',
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final player = RadioPlayer(skipAudio: true);
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: player));
    await tester.pumpAndSettle();

    expect(find.text('NIO Radio'), findsWidgets);
    expect(find.byTooltip('专辑收藏'), findsOneWidget);
    expect(find.byIcon(Icons.search), findsNothing);
    expect(find.text('今日推荐'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('全部播放'), findsOneWidget);
    expect(find.text('今日更新'), findsOneWidget);
    expect(find.text('早间新闻'), findsWidgets);

    await tester.tap(find.text('全部播放'));
    await tester.pumpAndSettle();
    expect(player.current?.id, 11);
    expect(player.playing, isTrue);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.byTooltip('打开播放列表'), findsOneWidget);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('全部专辑'), findsWidgets);
    expect(find.text('今日推荐'), findsOneWidget);
    expect(tester.getTopLeft(find.text('全部专辑').first).dx, greaterThan(8));
    await tester.pumpAndSettle();
    expect(find.text('资讯热点'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('今日推荐'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    expect(find.text('资讯热点'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_border), findsWidgets);
    expect(find.byIcon(Icons.star_border), findsNothing);

    await tester.tap(find.byTooltip('搜索').last);
    await tester.pumpAndSettle();
    expect(find.text('搜索专辑'), findsOneWidget);

    // Back from search returns to the albums screen on the stack, then home.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    expect(find.text('搜索专辑'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);
  });

  testWidgets('album auto-loads next page without a button', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode({'result': []}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }
      if (request.url.toString() == albumListUrl) {
        final page = int.tryParse(Uri.splitQueryString(request.body)['pagenum'] ?? '1') ?? 1;
        final start = (page - 1) * 30;
        return http.Response(
          jsonEncode({
            'result': {
              'haveNext': page == 1 ? 1 : 0,
              'dataList': [
                for (var i = start; i < start + 30 && i < 35; i++)
                  {
                    'audioId': 100 + i,
                    'audioName': '专辑节目${i + 1}',
                    'albumId': 5,
                    'albumName': '资讯充电站',
                    'albumPic': '',
                    'host': '',
                    'duration': 60000,
                    'onlineTime': nowMs,
                    'aacPlayUrl192': 'https://cdn.example/e.m4a',
                  },
              ],
            },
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
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资讯充电站').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('资讯热点'), findsOneWidget);
    expect(tester.getTopLeft(find.byTooltip('返回全部专辑')).dx, greaterThan(8));
    await tester.pumpAndSettle();
    expect(find.text('加载更多'), findsNothing);
    expect(find.text('专辑节目1'), findsOneWidget);
    await tester.fling(find.byType(ListView).last, const Offset(0, -4000), 3000);
    await tester.pumpAndSettle();
    expect(find.text('专辑节目35'), findsOneWidget);
    await tester.tap(find.byTooltip('返回全部专辑'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('资讯热点'), findsOneWidget);
    expect(tester.getTopLeft(find.byTooltip('返回全部专辑')).dx, greaterThan(8));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回全部专辑'), findsNothing);
    expect(find.text('资讯热点'), findsOneWidget);
  });

  testWidgets('queue sheet switches tabs while playback is paused', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final player = RadioPlayer(skipAudio: true);
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _catalogOnlyClient(nowMs)), player: player));
    await tester.pumpAndSettle();

    await tester.tap(find.text('全部播放'));
    await tester.pumpAndSettle();
    expect(player.current?.id, 11);
    await tester.tap(find.byTooltip('打开播放列表'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.music_note), findsOneWidget);

    await tester.tap(find.byKey(const Key('queue-tab-history')));
    await tester.pump();
    expect(find.byIcon(Icons.music_note), findsNothing);
    expect(find.text('播放列表是空的'), findsNothing);
  });

  testWidgets('favorites survive an app restart', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _catalogOnlyClient(nowMs)), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite), findsNothing);
    await tester.ensureVisible(find.byTooltip('收藏 资讯充电站'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收藏 资讯充电站'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite), findsOneWidget);

    // Simulate a process restart: unmount the app so state is disposed, then remount.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _catalogOnlyClient(nowMs)), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.byTooltip('取消收藏 资讯充电站'), findsOneWidget);
  });

  testWidgets('home opens album favorites instead of search', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _catalogOnlyClient(nowMs)), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    expect(find.byTooltip('专辑收藏'), findsOneWidget);
    expect(find.byTooltip('搜索'), findsNothing);
    expect(find.byIcon(Icons.search), findsNothing);

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    expect(find.text('专辑收藏'), findsWidgets);
    expect(find.text('还没有收藏专辑'), findsOneWidget);
    expect(find.text('在「全部专辑」里点击专辑标题右侧的 ☆ 即可订阅，之后这里会显示有更新的专辑。'), findsOneWidget);

    await tester.tap(find.text('去全部专辑看看'));
    await tester.pumpAndSettle();
    expect(find.text('全部专辑'), findsWidgets);
    expect(find.byTooltip('搜索'), findsOneWidget);

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('搜索专辑'), findsOneWidget);
  });

  testWidgets('favorites badge lists albums newer than the seen watermark', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final seenAt = nowMs - const Duration(hours: 1).inMilliseconds;
    SharedPreferences.setMockInitialValues({
      'favorites': <String>['5'],
      'albums_seen_at': seenAt,
    });
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _catalogOnlyClient(nowMs)), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('favorites-update-dot')), findsOneWidget);
    final dot = tester.widget<DecoratedBox>(find.byKey(const Key('favorites-update-dot')));
    expect((dot.decoration as BoxDecoration).color, NioColors.lightTeal);
    expect(tester.getSize(find.byKey(const Key('favorites-update-dot'))), const Size(8, 8));

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    expect(find.text('有更新'), findsOneWidget);
    expect(find.text('资讯充电站'), findsWidgets);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('read.5'), seenAt);
    expect(find.byKey(const Key('favorites-update-dot')), findsNothing);

    await tester.tap(find.byTooltip('返回主页'));
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);
    expect(find.byKey(const Key('favorites-update-dot')), findsOneWidget);

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部标为已读'));
    await tester.pumpAndSettle();
    expect(prefs.getInt('read.5'), nowMs);
    expect(find.text('有更新'), findsNothing);
    expect(find.text('资讯充电站'), findsWidgets);
  });

  testWidgets('hides mini player while splash is showing', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final player = RadioPlayer(skipAudio: true);
    player.restore(
      queue: [
        Episode(
          id: 11,
          title: '早间新闻',
          albumId: 5,
          albumName: '资讯充电站',
          albumPic: '',
          host: '',
          durationMs: 60000,
          onlineTime: nowMs,
          audioUrl: 'https://cdn.example/a.m4a',
        ),
      ],
      index: 0,
      history: const [],
    );
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _catalogOnlyClient(nowMs)), player: player));
    expect(find.byTooltip('打开播放列表'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byTooltip('打开播放列表'), findsOneWidget);
  });

  testWidgets('grid hearts stay level when one subtitle wraps to two lines', (tester) async {
    Album album(int id, String name, String subtitle) => Album(
          id: id,
          name: name,
          imageUrl: '',
          directorySubtitle: subtitle,
          evergreen: false,
        );

    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 360,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AlbumRow(
                      album: album(1, '前方加速度', '今天'),
                      grid: true,
                      favorited: true,
                      onOpen: () {},
                      onToggleFavorite: () {},
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: AlbumRow(
                      album: album(2, '果壳时间', '这是一段会折成两行的很长副标题，用来拉开卡片高度，确认心形仍对齐封面底边。' * 2),
                      grid: true,
                      onOpen: () {},
                      onToggleFavorite: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final shortCard = tester.getSize(find.byType(AlbumRow).at(0));
    final longCard = tester.getSize(find.byType(AlbumRow).at(1));
    expect(longCard.height, greaterThan(shortCard.height + 8));

    final shortHeart = tester.getTopLeft(find.byTooltip('取消收藏 前方加速度'));
    final longHeart = tester.getTopLeft(find.byTooltip('收藏 果壳时间'));
    expect((shortHeart.dy - longHeart.dy).abs(), lessThan(1));
  });
}
