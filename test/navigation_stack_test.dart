import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

Map<String, dynamic> _albumJson(int id, String name, {String category = 'news', required int nowMs}) => {
      'id': id,
      'name': name,
      'imageUrl': '',
      'category': category,
      'episodeCount': 1,
      'latestEpisode': {
        'id': id * 100,
        'title': '$name节目',
        'albumId': id,
        'albumName': name,
        'albumPic': '',
        'host': '',
        'duration': 60000,
        'onlineTime': nowMs,
        'audioUrl': 'https://cdn.example/$id.m4a',
      },
    };

http.Client _client(int nowMs, List<Map<String, dynamic>> albums) {
  return MockClient((request) async {
    final url = request.url.toString();
    if (url == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: _jsonHeaders);
    }
    if (url == albumListUrl) {
      return http.Response(
        jsonEncode({'result': {'haveNext': 0, 'dataList': []}}),
        200,
        headers: _jsonHeaders,
      );
    }
    return http.Response(
      jsonEncode({'generatedAt': nowMs, 'albums': albums}),
      200,
      headers: _jsonHeaders,
    );
  });
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required List<Map<String, dynamic>> albums,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  await tester.pumpWidget(
    NioRadioApp(api: NioApi(client: _client(nowMs, albums)), player: RadioPlayer(skipAudio: true)),
  );
  await tester.pumpAndSettle();
}

Finder _inSearch(Finder finder) => find.descendant(of: find.byType(SearchView), matching: finder);

void main() {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  final albums = [
    _albumJson(5, '资讯充电站', nowMs: nowMs),
    _albumJson(11, '乐行记', category: 'audio', nowMs: nowMs),
  ];

  testWidgets('albums -> search -> back returns to albums before home', (tester) async {
    await _pumpApp(tester, albums: albums);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchView), findsOneWidget);
    expect(find.byType(AlbumsScreen), findsNothing);
    expect(find.byTooltip('返回全部专辑'), findsOneWidget);

    // The search back button pops to albums, not home.
    await tester.tap(find.byTooltip('返回全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    expect(find.byType(SearchView), findsNothing);

    // System back pops the albums screen to home.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsNothing);
    expect(find.text('今日推荐'), findsOneWidget);
  });

  testWidgets('favorites empty state -> albums -> back returns to favorites', (tester) async {
    await _pumpApp(tester, albums: albums);

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesView), findsOneWidget);
    expect(find.text('还没有收藏专辑'), findsOneWidget);

    await tester.tap(find.text('去全部专辑看看'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    expect(find.byTooltip('返回专辑收藏'), findsOneWidget);

    await tester.tap(find.byTooltip('返回专辑收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesView), findsOneWidget);
    expect(find.byType(AlbumsScreen), findsNothing);
    expect(find.text('还没有收藏专辑'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今日推荐'), findsOneWidget);
  });

  testWidgets('a deep stack unwinds one screen at a time with matching tooltips', (tester) async {
    await _pumpApp(tester, albums: albums);

    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('去全部专辑看看'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回专辑收藏'), findsOneWidget);

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    await tester.tap(_inSearch(find.text('资讯充电站')).first);
    await tester.pumpAndSettle();
    expect(find.byType(AlbumView), findsOneWidget);
    expect(find.byTooltip('返回搜索'), findsOneWidget);

    await tester.tap(find.byTooltip('返回搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchView), findsOneWidget);

    await tester.tap(find.byTooltip('返回全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    expect(find.byTooltip('返回专辑收藏'), findsOneWidget);

    await tester.tap(find.byTooltip('返回专辑收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesView), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesView), findsNothing);
    expect(find.text('今日推荐'), findsOneWidget);
  });

  testWidgets('album back tooltip names the screen it returns to', (tester) async {
    await _pumpApp(tester, albums: albums, prefs: {'favorites': <String>['5']});

    // Opened from all albums.
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlbumsScreen), matching: find.text('资讯充电站')).first);
    await tester.pumpAndSettle();
    expect(find.byType(AlbumView), findsOneWidget);
    expect(find.byTooltip('返回全部专辑'), findsOneWidget);
    await tester.tap(find.byTooltip('返回全部专辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);

    // Opened from search.
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '资讯');
    await tester.pump(searchDebounceDuration + const Duration(milliseconds: 10));
    await tester.tap(_inSearch(find.text('资讯充电站')).first);
    await tester.pumpAndSettle();
    expect(find.byType(AlbumView), findsOneWidget);
    expect(find.byTooltip('返回搜索'), findsOneWidget);
    await tester.tap(find.byTooltip('返回搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchView), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '资讯');
    expect(_inSearch(find.text('资讯充电站')), findsOneWidget);
    expect(_inSearch(find.text('乐行记')), findsNothing);

    // Opened from favorites.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('专辑收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(FavoritesView), matching: find.text('资讯充电站')).first);
    await tester.pumpAndSettle();
    expect(find.byType(AlbumView), findsOneWidget);
    expect(find.byTooltip('返回专辑收藏'), findsOneWidget);
    await tester.tap(find.byTooltip('返回专辑收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesView), findsOneWidget);
  });

  testWidgets('opening an album from search dismisses the keyboard', (tester) async {
    await _pumpApp(tester, albums: albums);
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    final focusNode = editable.widget.focusNode;
    expect(focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.enterText(find.byType(TextField), '资讯');
    await tester.pump(searchDebounceDuration + const Duration(milliseconds: 10));
    await tester.tap(_inSearch(find.text('资讯充电站')).first);
    await tester.pumpAndSettle();

    expect(find.byType(AlbumView), findsOneWidget);
    expect(focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('search field uses the search action and submitting dismisses the keyboard', (tester) async {
    await _pumpApp(tester, albums: albums);
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.textInputAction, TextInputAction.search);
    expect(field.autofocus, isTrue);
    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editable.widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.enterText(find.byType(TextField), '资讯');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();

    expect(editable.widget.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    // Submitting applies the filter right away instead of waiting for the debounce.
    expect(_inSearch(find.text('资讯充电站')), findsOneWidget);
    expect(_inSearch(find.text('乐行记')), findsNothing);
  });

  testWidgets('search filtering is debounced by ~120ms and the clear button applies at once', (tester) async {
    await _pumpApp(tester, albums: albums);
    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();

    expect(_inSearch(find.text('资讯充电站')), findsOneWidget);
    expect(_inSearch(find.text('乐行记')), findsOneWidget);

    await tester.enterText(find.byType(TextField), '乐行');
    await tester.pump(const Duration(milliseconds: 60));
    // Still showing the unfiltered directory.
    expect(_inSearch(find.text('资讯充电站')), findsOneWidget);
    expect(_inSearch(find.text('乐行记')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 61));
    expect(_inSearch(find.text('乐行记')), findsOneWidget);
    expect(_inSearch(find.text('资讯充电站')), findsNothing);

    // Rapid typing restarts the debounce window.
    await tester.enterText(find.byType(TextField), '资');
    await tester.pump(const Duration(milliseconds: 60));
    await tester.enterText(find.byType(TextField), '资讯');
    await tester.pump(const Duration(milliseconds: 60));
    expect(_inSearch(find.text('乐行记')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 61));
    expect(_inSearch(find.text('资讯充电站')), findsOneWidget);
    expect(_inSearch(find.text('乐行记')), findsNothing);

    // Clearing the field restores the directory without waiting for the debounce.
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(_inSearch(find.text('资讯充电站')), findsOneWidget);
    expect(_inSearch(find.text('乐行记')), findsOneWidget);
  });

  testWidgets('albums scroll position and expanded category survive search and back', (tester) async {
    final many = [
      for (var i = 1; i <= 15; i++) _albumJson(i, '资讯专辑$i', nowMs: nowMs),
    ];
    await _pumpApp(tester, albums: many);

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pumpAndSettle();

    final scrollable = find.descendant(of: find.byType(AlbumsScreen), matching: find.byType(Scrollable));
    Finder inAlbums(String text) => find.descendant(of: find.byType(AlbumsScreen), matching: find.text(text));
    await tester.fling(find.byType(ListView), const Offset(0, -6000), 3000);
    await tester.pumpAndSettle();
    // Collapsed category shows only the first 12 albums.
    expect(inAlbums('资讯专辑12'), findsOneWidget);
    expect(inAlbums('资讯专辑13'), findsNothing);

    await tester.fling(find.byType(ListView), const Offset(0, 6000), 3000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('资讯热点'));
    await tester.pumpAndSettle();
    await tester.fling(find.byType(ListView), const Offset(0, -6000), 3000);
    await tester.pumpAndSettle();
    expect(inAlbums('资讯专辑15'), findsOneWidget);
    final pixels = tester.state<ScrollableState>(scrollable).position.pixels;
    expect(pixels, greaterThan(100));

    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchView), findsOneWidget);
    expect(find.byType(AlbumsScreen), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsScreen), findsOneWidget);
    // The expanded category and the scroll offset are both preserved.
    expect(inAlbums('资讯专辑15'), findsOneWidget);
    expect(tester.state<ScrollableState>(scrollable).position.pixels, closeTo(pixels, 0.5));
  });
}
