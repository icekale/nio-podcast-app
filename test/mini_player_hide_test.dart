import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _headers = {'content-type': 'application/json; charset=utf-8'};

Episode _episode() => Episode(
      id: 1,
      title: '当前节目',
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 1700000000000,
      audioUrl: 'https://cdn.example/now.m4a',
    );

http.Client _client() {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  return MockClient((request) async {
    final url = request.url.toString();
    if (url == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: _headers);
    }
    if (url == albumListUrl) {
      return http.Response(jsonEncode({'result': {'haveNext': 0, 'dataList': []}}), 200, headers: _headers);
    }
    return http.Response(
      jsonEncode({
        'generatedAt': nowMs,
        'albums': [
          for (var id = 1; id <= 24; id++)
            {
              'id': id,
              'name': '专辑$id',
              'imageUrl': '',
              'category': 'news',
              'latestEpisode': {
                'id': 100 + id,
                'title': '节目$id',
                'albumId': id,
                'albumName': '专辑$id',
                'albumPic': '',
                'host': '',
                'duration': 60000,
                'onlineTime': nowMs,
                'audioUrl': 'https://cdn.example/$id.m4a',
              },
            },
        ],
      }),
      200,
      headers: _headers,
    );
  });
}

RadioPlayer _makePlayer({String? error}) {
  final player = RadioPlayer(skipAudio: true);
  player.restore(
    queue: [_episode()],
    index: 0,
    history: const [],
    position: const Duration(seconds: 20),
    duration: const Duration(minutes: 1),
  );
  player.error = error;
  return player;
}

Future<void> _pumpApp(WidgetTester tester, RadioPlayer player) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: nioTheme(Brightness.light),
      home: RadioApp(api: NioApi(client: _client()), player: player),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openAlbums(WidgetTester tester) async {
  await tester.tap(find.byTooltip('全部专辑'));
  await tester.pumpAndSettle();
}

Finder get _miniPlayer => find.byType(MiniPlayerBar);

Finder get _progress => find.descendant(of: _miniPlayer, matching: find.byType(Slider));

bool _miniHidden(WidgetTester tester) {
  final ignores = tester.widgetList<IgnorePointer>(find.ancestor(of: _miniPlayer, matching: find.byType(IgnorePointer)));
  return ignores.any((widget) => widget.ignoring);
}

double _miniTop(WidgetTester tester) => tester.getTopLeft(_miniPlayer).dy;

Future<void> _scrollAlbums(WidgetTester tester, double dy) async {
  final list = find.descendant(of: find.byType(AlbumsScreen), matching: find.byType(ListView)).first;
  await tester.drag(list, Offset(0, dy));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('hides after scrolling down and returns on scroll up', (tester) async {
    await _pumpApp(tester, _makePlayer());
    await _openAlbums(tester);
    final screenHeight = tester.getSize(find.byType(RadioApp)).height;
    final expandedHeight = tester.getSize(_miniPlayer).height;
    expect(_miniHidden(tester), isFalse);
    expect(_progress, findsOneWidget);
    expect(find.byTooltip('打开播放列表'), findsOneWidget);
    expect(_miniTop(tester) + expandedHeight, closeTo(screenHeight - 12, 0.5));

    await _scrollAlbums(tester, -40);
    expect(_miniHidden(tester), isFalse, reason: '未到 48dp 阈值不应隐藏');

    await _scrollAlbums(tester, -160);
    expect(_miniHidden(tester), isTrue);
    expect(_miniPlayer.hitTestable(), findsNothing);
    expect(tester.getSize(_miniPlayer).height, closeTo(expandedHeight, 0.5), reason: '整条滑出而不是缩小');
    expect(_miniTop(tester), greaterThanOrEqualTo(screenHeight));
    expect(_progress, findsOneWidget);

    await _scrollAlbums(tester, 80);
    expect(_miniHidden(tester), isFalse);
    expect(_miniPlayer.hitTestable(), findsOneWidget);
    expect(_miniTop(tester) + expandedHeight, closeTo(screenHeight - 12, 0.5));
  });

  testWidgets('stays visible at the top of the list', (tester) async {
    await _pumpApp(tester, _makePlayer());
    await _openAlbums(tester);
    await _scrollAlbums(tester, -200);
    expect(_miniHidden(tester), isTrue);

    await _scrollAlbums(tester, 800);
    expect(_miniHidden(tester), isFalse);
  });

  testWidgets('stays visible while the player shows an error', (tester) async {
    await _pumpApp(tester, _makePlayer(error: '音频加载失败，请检查网络后重试'));
    await _openAlbums(tester);

    await _scrollAlbums(tester, -200);

    expect(_miniHidden(tester), isFalse);
    expect(_progress, findsOneWidget);
    expect(find.text('音频加载失败，请检查网络后重试'), findsOneWidget);
    expect(find.byTooltip('打开播放列表'), findsOneWidget);
  });

  testWidgets('shows again after navigating to another screen', (tester) async {
    await _pumpApp(tester, _makePlayer());
    await _openAlbums(tester);
    await _scrollAlbums(tester, -200);
    expect(_miniHidden(tester), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(_miniHidden(tester), isFalse);
  });
}
