import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:nio_radio/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Episode _episode({int id = 11, String audioUrl = 'https://cdn.example/a.m4a', String title = '早间新闻'}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 1700000000000,
      audioUrl: audioUrl,
    );

http.Client _client() {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  return MockClient((request) async {
    final url = request.url.toString();
    if (url == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (url == albumListUrl) {
      return http.Response(
        jsonEncode({'result': {'haveNext': 0, 'dataList': []}}),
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
}

Future<RadioPlayer> _pumpApp(
  WidgetTester tester, {
  required double bottomInset,
  double textScale = 1.0,
  RadioPlayer? player,
}) async {
  final p = player ?? RadioPlayer(skipAudio: true);
  if (p.current == null) {
    p.restore(queue: [_episode()], index: 0, history: const []);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: nioTheme(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: EdgeInsets.only(bottom: bottomInset),
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: RadioApp(api: NioApi(client: _client()), player: p),
    ),
  );
  await tester.pumpAndSettle();
  return p;
}

double _homeListBottom(WidgetTester tester) {
  final sliver = tester.widget<SliverPadding>(find.byType(SliverPadding));
  return sliver.padding.resolve(TextDirection.ltr).bottom;
}

double _screenListBottom(WidgetTester tester, Finder screen) {
  final listView = tester.widget<ListView>(find.descendant(of: screen, matching: find.byType(ListView)));
  return listView.padding!.resolve(TextDirection.ltr).bottom;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('listBottomPadding matches web max(160, player) + max(12, safe) + 8', () {
    expect(listBottomPadding(0), 180);
    expect(listBottomPadding(24), 192);
    expect(listBottomPadding(48), 216);
    expect(listBottomPadding(24, miniPlayerHeight: 128), 192);
    expect(listBottomPadding(24, miniPlayerHeight: 200), 232);
    expect(miniPlayerBottomOffset(0), 12);
    expect(miniPlayerBottomOffset(24), 24);
    expect(miniPlayerBottomOffset(48), 48);
  });

  for (final inset in [0.0, 24.0, 48.0]) {
    testWidgets('safe bottom $inset reserves list clearance and offsets the mini player once', (tester) async {
      await _pumpApp(tester, bottomInset: inset);
      final gap = miniPlayerBottomOffset(inset);
      final screenHeight = tester.getSize(find.byType(RadioApp)).height;
      final miniBottom = tester.getBottomLeft(find.byType(MiniPlayerBar)).dy;
      expect(screenHeight - miniBottom, gap);
      expect(_homeListBottom(tester), 160 + gap + 8);
    });
  }

  testWidgets('all five list pages share the bottom safe-area padding', (tester) async {
    await _pumpApp(tester, bottomInset: 24);
    expect(_homeListBottom(tester), 192);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    expect(_screenListBottom(tester, find.byType(AlbumsScreen)), 192);

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(_screenListBottom(tester, find.byType(SearchView)), 192);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    expect(_screenListBottom(tester, find.byType(FavoritesView)), 192);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlbumsScreen), matching: find.text('资讯充电站')).first);
    await tester.pumpAndSettle();
    expect(_screenListBottom(tester, find.byType(AlbumView)), 192);
    final title = find.descendant(of: find.byType(AlbumView), matching: find.text('资讯充电站'));
    expect(tester.getCenter(title).dx, closeTo(tester.getSize(find.byType(RadioApp)).width / 2, 0.5));
  });

  testWidgets('measured mini player height with large text raises list bottom padding', (tester) async {
    final player = RadioPlayer(skipAudio: true);
    await player.playQueue([_episode(audioUrl: '')], 0);
    expect(player.error, isNotNull);

    await _pumpApp(tester, bottomInset: 24, textScale: 2.0, player: player);
    final miniHeight = tester.getSize(find.byType(MiniPlayerBar)).height;
    expect(miniHeight, greaterThan(160));
    expect(_homeListBottom(tester), closeTo(miniHeight + 24 + 8, 0.5));
  });
}
