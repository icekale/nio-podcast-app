import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/launch_splash.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

Map<String, dynamic> _catalogJson(int nowMs, {String title = '目录节目'}) => {
      'generatedAt': nowMs,
      'albums': [
        {
          'id': 5,
          'name': '资讯充电站',
          'imageUrl': '',
          'category': 'news',
          'latestEpisode': {
            'id': 11,
            'title': title,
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
    };

Map<String, dynamic> _daytimePayload(int nowMs, String title) => {
      'serverTime': nowMs,
      'result': [
        {
          'audioId': 21,
          'audioName': title,
          'albumId': 7,
          'albumName': '日间专辑',
          'audioPic': '',
          'duration': 120000,
          'onlineTime': nowMs,
          'aacPlayUrl192': 'https://cdn.example/21.m4a',
        },
      ],
    };

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('home renders from the catalog while daytime is still loading', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final daytimeCompleter = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) return daytimeCompleter.future;
      return http.Response(jsonEncode(_catalogJson(nowMs)), 200, headers: _jsonHeaders);
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pump();
    await tester.pump();

    // The catalog alone renders the home screen; daytime is still pending.
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('今日推荐'), findsOneWidget);
    expect(find.text('目录节目'), findsWidgets);
    expect(find.text('今日更新'), findsOneWidget);

    daytimeCompleter.complete(
      http.Response(jsonEncode(_daytimePayload(nowMs, '日间节目')), 200, headers: _jsonHeaders),
    );
    await tester.pumpAndSettle();
    expect(find.text('日间'), findsOneWidget);
    expect(find.text('日间节目'), findsWidgets);
  });

  testWidgets('slow daytime is capped and never blocks the catalog home', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final daytimeCompleter = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) return daytimeCompleter.future;
      return http.Response(jsonEncode(_catalogJson(nowMs)), 200, headers: _jsonHeaders);
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pump();
    await tester.pump();
    expect(find.text('目录节目'), findsWidgets);
    expect(find.text('今日更新'), findsOneWidget);

    // After the ~2s cap the daytime request is abandoned; home stays usable.
    await tester.pump(daytimeLoadTimeout + const Duration(milliseconds: 50));
    expect(find.text('目录节目'), findsWidgets);
    expect(find.text('今日更新'), findsOneWidget);
    expect(find.byType(LaunchSplash), findsNothing);
    expect(tester.takeException(), isNull);

    // A response arriving after the cap is ignored instead of replacing home.
    daytimeCompleter.complete(
      http.Response(jsonEncode(_daytimePayload(nowMs, '迟到日间节目')), 200, headers: _jsonHeaders),
    );
    await tester.pumpAndSettle();
    expect(find.text('目录节目'), findsWidgets);
    expect(find.text('迟到日间节目'), findsNothing);
  });

  testWidgets('daytime arriving before the catalog is merged once the catalog lands', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final catalogCompleter = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode(_daytimePayload(nowMs, '日间节目')), 200, headers: _jsonHeaders);
      }
      return catalogCompleter.future;
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pump();
    await tester.pump();
    // Still on the splash: daytime alone cannot render the home screen.
    expect(find.byType(LaunchSplash), findsOneWidget);

    catalogCompleter.complete(
      http.Response(jsonEncode(_catalogJson(nowMs)), 200, headers: _jsonHeaders),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('日间'), findsOneWidget);
    expect(find.text('日间节目'), findsWidgets);
  });

  testWidgets('catalog failure shows the error page without waiting for daytime', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final daytimeCompleter = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) return daytimeCompleter.future;
      throw const SocketException('offline');
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pump();
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('目录暂时无法加载'), findsOneWidget);
    expect(find.text('无法连接服务器，请检查网络后重试'), findsOneWidget);

    // Let the daytime cap elapse and complete the late response; the error page stays.
    await tester.pump(daytimeLoadTimeout + const Duration(milliseconds: 50));
    daytimeCompleter.complete(
      http.Response(jsonEncode(_daytimePayload(nowMs, '迟到日间节目')), 200, headers: _jsonHeaders),
    );
    await tester.pumpAndSettle();
    expect(find.text('目录暂时无法加载'), findsOneWidget);
  });

  testWidgets('splash shows a progress line and 正在加载 semantics after 400ms', (tester) async {
    final handle = tester.ensureSemantics();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final catalogCompleter = Completer<http.Response>();
    final daytimeCompleter = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) return daytimeCompleter.future;
      return catalogCompleter.future;
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('正在加载'), findsNothing);

    await tester.pump(splashProgressDelay - const Duration(milliseconds: 1));
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.pump(const Duration(milliseconds: 2));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.bySemanticsLabel('正在加载'), findsOneWidget);

    catalogCompleter.complete(
      http.Response(jsonEncode(_catalogJson(nowMs)), 200, headers: _jsonHeaders),
    );
    daytimeCompleter.complete(
      http.Response(jsonEncode({'result': []}), 200, headers: _jsonHeaders),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('目录节目'), findsWidgets);
    handle.dispose();
  });
}
