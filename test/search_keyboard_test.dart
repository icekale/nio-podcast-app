import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

RadioPlayer _player(int nowMs) {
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
  return player;
}

double _searchListBottom(WidgetTester tester) {
  final listView = tester.widget<ListView>(find.descendant(of: find.byType(SearchView), matching: find.byType(ListView)));
  return listView.padding!.resolve(TextDirection.ltr).bottom;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('keyboard open on search hides the mini player and drops its list reserve', (tester) async {
    addTearDown(tester.view.reset);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: _player(nowMs)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(find.byType(MiniPlayerBar), findsOneWidget);
    expect(_searchListBottom(tester), listBottomPadding(0));

    // Keyboard opens (260 logical dp on the default 3x test view).
    tester.view.viewInsets = const FakeViewPadding(bottom: 780);
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayerBar), findsNothing);
    expect(_searchListBottom(tester), lessThan(180));
    expect(_searchListBottom(tester), kListPageTopPadding);

    // Keyboard closes: the mini player and its list clearance come back.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayerBar), findsOneWidget);
    expect(_searchListBottom(tester), listBottomPadding(0));
  });

  testWidgets('keyboard only hides the mini player while the search view is active', (tester) async {
    addTearDown(tester.view.reset);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: _player(nowMs)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayerBar), findsOneWidget);

    tester.view.viewInsets = const FakeViewPadding(bottom: 780);
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayerBar), findsOneWidget);
    final albumsList = tester.widget<ListView>(find.descendant(of: find.byType(AlbumsScreen), matching: find.byType(ListView)));
    expect(albumsList.padding!.resolve(TextDirection.ltr).bottom, listBottomPadding(0));

    // Leaving search after the keyboard closes restores the mini player on albums,
    // and popping again returns home.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayerBar), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    expect(find.byType(MiniPlayerBar), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);
    expect(find.byType(MiniPlayerBar), findsOneWidget);
  });
}
