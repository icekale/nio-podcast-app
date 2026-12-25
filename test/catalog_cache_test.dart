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
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/store.dart';
import 'package:nio_radio/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

Map<String, dynamic> _catalogJson({required int nowMs, String title = '目录节目', int id = 11}) => {
      'generatedAt': nowMs,
      'albums': [
        {
          'id': 5,
          'name': '资讯充电站',
          'imageUrl': '',
          'category': 'news',
          'episodeCount': 35,
          'latestEpisode': {
            'id': id,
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

Episode _episode(int id, String title) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 1700000000000,
      audioUrl: 'https://cdn.example/a.m4a',
    );

Map<String, dynamic> _albumEpisode(int i) => {
      'audioId': 100 + i,
      'audioName': '节目$i',
      'albumId': 5,
      'albumName': '资讯充电站',
      'albumPic': '',
      'host': '',
      'duration': 60000,
      'onlineTime': 1700000000000,
      'aacPlayUrl192': 'https://cdn.example/$i.m4a',
    };

Map<String, dynamic> _daytimePayload(int nowMs, List<Map<String, dynamic>> items) => {
      'serverTime': nowMs,
      'result': items,
    };

Widget _albumHost(NioApi api) {
  return MaterialApp(
    theme: nioTheme(Brightness.light),
    home: Scaffold(
      body: AlbumView(
        api: api,
        album: const Album(id: 5, name: '资讯充电站', imageUrl: '', episodeCount: 35, evergreen: false),
        favorited: false,
        onBack: () {},
        onPlay: (_, _) {},
        onAddLater: (episode) => LaterAddResult(added: true, items: [episode]),
        onToggleFavorite: () {},
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('catalog cache storage', () {
    test('catalog and daytime lists round-trip through SharedPreferences', () async {
      final prefs = await SharedPreferences.getInstance();
      final catalog = Catalog.fromJson(_catalogJson(nowMs: 1700000000000, title: '缓存目录节目'));
      await saveCachedCatalog(prefs, catalog);

      final loaded = loadCachedCatalog(prefs)!;
      final album = loaded.albums.single;
      expect(album.name, '资讯充电站');
      expect(album.category, 'news');
      expect(album.episodeCount, 35);
      expect(album.latestEpisode!.title, '缓存目录节目');
      expect(album.latestEpisode!.durationMs, 60000);
      expect(album.latestEpisode!.audioUrl, 'https://cdn.example/a.m4a');

      await saveCachedDaytime(prefs, episodes: [_episode(21, '日间节目')], liveEpisodes: const []);
      final daytime = loadCachedDaytime(prefs)!;
      expect(daytime.episodes.single.title, '日间节目');
      expect(daytime.liveEpisodes, isEmpty);
    });

    test('corrupt cache entries are ignored', () async {
      SharedPreferences.setMockInitialValues({'catalog_cache': '{broken', 'daytime_cache': '[]'});
      final prefs = await SharedPreferences.getInstance();
      expect(loadCachedCatalog(prefs), isNull);
      expect(loadCachedDaytime(prefs), isNull);
    });

    test('cached live streams outside their broadcast window are dropped', () async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().millisecondsSinceEpoch;
      Episode live(int id, int start) => Episode(
            id: id,
            title: '直播$id',
            albumId: 0,
            albumName: 'NIO Radio',
            albumPic: '',
            host: '',
            durationMs: 0,
            onlineTime: 0,
            audioUrl: 'https://cdn.example/live.m3u8',
            playbackMode: 'live',
            liveState: '1',
            liveStartTime: start,
            liveDuration: 3600000,
          );
      await saveCachedDaytime(
        prefs,
        episodes: const [],
        liveEpisodes: [live(31, now - 60000), live(32, now - 7200000)],
      );
      final loaded = loadCachedDaytime(prefs)!;
      expect(loaded.liveEpisodes.map((episode) => episode.id), [31]);
    });
  });

  group('NioApi network error mapping', () {
    test('maps TimeoutException to a Chinese ApiException', () async {
      final api = NioApi(client: MockClient((_) async => throw TimeoutException('slow')));
      await expectLater(
        api.fetchCatalog(),
        throwsA(
          isA<ApiException>()
              .having((error) => error.code, 'code', 'NETWORK')
              .having((error) => error.message, 'message', contains('请检查网络')),
        ),
      );
    });

    test('maps SocketException to a Chinese ApiException', () async {
      final api = NioApi(client: MockClient((_) async => throw const SocketException('offline')));
      await expectLater(
        api.fetchCatalog(),
        throwsA(
          isA<ApiException>()
              .having((error) => error.code, 'code', 'NETWORK')
              .having((error) => error.message, 'message', '无法连接服务器，请检查网络后重试'),
        ),
      );
    });

    test('maps FormatException from malformed JSON to a Chinese ApiException', () async {
      final api = NioApi(client: MockClient((_) async => http.Response('{not json', 200)));
      await expectLater(
        api.fetchCatalog(),
        throwsA(
          isA<ApiException>()
              .having((error) => error.code, 'code', 'NETWORK')
              .having((error) => error.message, 'message', contains('数据格式')),
        ),
      );
    });

    test('maps failures for album pages and daytime too', () async {
      final api = NioApi(client: MockClient((_) async => throw const SocketException('offline')));
      await expectLater(api.fetchAlbumPage(5), throwsA(isA<ApiException>()));
      await expectLater(api.fetchDaytimeEpisodes(), throwsA(isA<ApiException>()));
    });

    test('keeps explicit HTTP errors as ApiException', () async {
      final api = NioApi(client: MockClient((_) async => http.Response('oops', 500)));
      await expectLater(
        api.fetchCatalog(),
        throwsA(isA<ApiException>().having((error) => error.code, 'code', 'HTTP_ERROR')),
      );
    });
  });

  testWidgets('cached catalog and daytime render home while the network refreshes', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final prefs = await SharedPreferences.getInstance();
    await saveCachedCatalog(prefs, Catalog.fromJson(_catalogJson(nowMs: nowMs, title: '缓存目录节目')));
    await saveCachedDaytime(prefs, episodes: [_episode(21, '缓存日间节目')], liveEpisodes: const []);

    final catalogCompleter = Completer<http.Response>();
    var offline = true;
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode(_daytimePayload(nowMs, const [])), 200, headers: _jsonHeaders);
      }
      if (offline) return catalogCompleter.future;
      return http.Response(
        jsonEncode(_catalogJson(nowMs: nowMs, title: '刷新目录节目')),
        200,
        headers: _jsonHeaders,
      );
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pump();
    await tester.pump();

    // The cached home paints before the catalog request finishes.
    expect(find.byType(CatalogErrorView), findsNothing);
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('缓存日间节目'), findsWidgets);
    expect(find.text('缓存目录节目'), findsWidgets);
    final hydrating = tester.widget<HomeScreen>(find.byType(HomeScreen));
    expect(hydrating.stale, isTrue);
    expect(hydrating.refreshing, isTrue);
    expect(find.text('正在刷新目录…'), findsOneWidget);

    // A failed refresh keeps the cached content with the refresh-failed notice.
    catalogCompleter.completeError(const SocketException('offline'));
    await tester.pumpAndSettle();
    expect(find.byType(CatalogErrorView), findsNothing);
    expect(find.text('缓存日间节目'), findsWidgets);
    expect(find.text('缓存目录节目'), findsWidgets);
    expect(find.text('目录刷新失败，继续使用缓存内容'), findsOneWidget);
    expect(find.text('刷新目录'), findsOneWidget);
    final failed = tester.widget<HomeScreen>(find.byType(HomeScreen));
    expect(failed.stale, isTrue);
    expect(failed.refreshing, isFalse);

    // Retrying with a healthy network replaces the cached catalog.
    offline = false;
    await tester.tap(find.text('刷新目录'));
    await tester.pumpAndSettle();
    expect(find.text('刷新目录节目'), findsOneWidget);
    expect(find.text('目录刷新失败，继续使用缓存内容'), findsNothing);
    expect(tester.widget<HomeScreen>(find.byType(HomeScreen)).stale, isFalse);
    expect(loadCachedCatalog(prefs)!.albums.single.latestEpisode!.title, '刷新目录节目');
  });

  testWidgets('stale catalog notice stays visible above a long cached episode list', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final prefs = await SharedPreferences.getInstance();
    final albums = [
      for (var i = 1; i <= 12; i++)
        {
          'id': i,
          'name': '专辑$i',
          'imageUrl': '',
          'category': 'news',
          'episodeCount': 1,
          'latestEpisode': {
            'id': 100 + i,
            'title': '缓存节目$i',
            'albumId': i,
            'albumName': '专辑$i',
            'albumPic': '',
            'host': '',
            'duration': 60000,
            'onlineTime': nowMs - i * 1000,
            'audioUrl': 'https://cdn.example/$i.m4a',
          },
        },
    ];
    await saveCachedCatalog(prefs, Catalog.fromJson({'generatedAt': nowMs, 'albums': albums}));
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode(_daytimePayload(nowMs, const [])), 200, headers: _jsonHeaders);
      }
      throw const SocketException('offline');
    });
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    expect(find.text('目录刷新失败，继续使用缓存内容'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('目录刷新失败，继续使用缓存内容')).dy, lessThan(600));
    expect(tester.getTopLeft(find.text('缓存节目12')).dy, greaterThan(600));
  });

  testWidgets('first launch network failure shows a readable Chinese error page with reload', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var offline = true;
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode(_daytimePayload(nowMs, const [])), 200, headers: _jsonHeaders);
      }
      if (offline) throw const SocketException('offline');
      return http.Response(
        jsonEncode(_catalogJson(nowMs: nowMs, title: '恢复节目')),
        200,
        headers: _jsonHeaders,
      );
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    expect(find.byType(CatalogErrorView), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    expect(find.text('目录暂时无法加载'), findsOneWidget);
    expect(find.text('无法连接服务器，请检查网络后重试'), findsOneWidget);
    expect(find.textContaining('SocketException'), findsNothing);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    final reload = find.widgetWithText(FilledButton, '重新加载');
    expect(reload, findsOneWidget);
    expect(tester.getSize(reload).height, greaterThanOrEqualTo(44));

    offline = false;
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.byType(CatalogErrorView), findsNothing);
    expect(find.text('恢复节目'), findsWidgets);
  });

  testWidgets('malformed catalog JSON shows a readable format message instead of raw text', (tester) async {
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode({'result': []}), 200, headers: _jsonHeaders);
      }
      return http.Response('{not json', 200, headers: _jsonHeaders);
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    expect(find.byType(CatalogErrorView), findsOneWidget);
    expect(find.text('目录暂时无法加载'), findsOneWidget);
    expect(find.text('服务返回的数据格式有误，请稍后重试'), findsOneWidget);
    expect(find.textContaining('FormatException'), findsNothing);
  });

  testWidgets('catalog error state reflows at 320dp and 200% text', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    final client = MockClient((request) async {
      if (request.url.toString() == daytimeUrl) {
        return http.Response(jsonEncode({'result': []}), 200, headers: _jsonHeaders);
      }
      throw const SocketException('offline');
    });

    await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('目录暂时无法加载'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    final reload = find.widgetWithText(FilledButton, '重新加载');
    expect(tester.getSize(reload).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(reload).width, lessThanOrEqualTo(240));
  });

  testWidgets('album page 2 failure keeps loaded episodes and retries page 2 at the end', (tester) async {
    final requestedPages = <int>[];
    var page2Attempts = 0;
    final client = MockClient((request) async {
      final page = int.tryParse(Uri.splitQueryString(request.body)['pagenum'] ?? '1') ?? 1;
      requestedPages.add(page);
      if (page == 1) {
        return http.Response(
          jsonEncode({
            'result': {
              'haveNext': 1,
              'dataList': [for (var i = 1; i <= 30; i++) _albumEpisode(i)],
            },
          }),
          200,
          headers: _jsonHeaders,
        );
      }
      page2Attempts++;
      if (page2Attempts == 1) {
        return http.Response('offline', 500);
      }
      return http.Response(
        jsonEncode({
          'result': {
            'haveNext': 0,
            'dataList': [for (var i = 31; i <= 35; i++) _albumEpisode(i)],
          },
        }),
        200,
        headers: _jsonHeaders,
      );
    });

    await tester.pumpWidget(_albumHost(NioApi(client: client)));
    await tester.pumpAndSettle();
    expect(find.text('节目1'), findsOneWidget);

    await tester.fling(find.byType(ListView), const Offset(0, -6000), 3000);
    await tester.pumpAndSettle();
    expect(requestedPages, [1, 2]);
    expect(find.text('节目30'), findsOneWidget);
    expect(find.text('节目加载失败，请检查网络后重试'), findsOneWidget);
    expect(find.text('正在加载下一页…'), findsNothing);

    // The error row sits at the end of the loaded list, not above it.
    await tester.ensureVisible(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('重新加载')).dy,
      greaterThan(tester.getTopLeft(find.text('节目30')).dy),
    );
    expect(find.text('节目1'), findsNothing);

    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(requestedPages, [1, 2, 2]);
    expect(find.text('节目加载失败，请检查网络后重试'), findsNothing);

    await tester.fling(find.byType(ListView), const Offset(0, -2000), 2000);
    await tester.pumpAndSettle();
    expect(find.text('节目35'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('节目31'), findsOneWidget);

    // Scrolling back up confirms the earlier pages were kept, not reset.
    await tester.fling(find.byType(ListView), const Offset(0, 12000), 4000);
    await tester.pumpAndSettle();
    expect(find.text('节目1'), findsOneWidget);
  });

  testWidgets('album page 1 failure shows the error row and reloads page 1', (tester) async {
    final requestedPages = <int>[];
    var failFirst = true;
    final client = MockClient((request) async {
      final page = int.tryParse(Uri.splitQueryString(request.body)['pagenum'] ?? '1') ?? 1;
      requestedPages.add(page);
      if (failFirst) {
        failFirst = false;
        return http.Response('offline', 500);
      }
      return http.Response(
        jsonEncode({
          'result': {
            'haveNext': 0,
            'dataList': [_albumEpisode(1), _albumEpisode(2)],
          },
        }),
        200,
        headers: _jsonHeaders,
      );
    });

    await tester.pumpWidget(_albumHost(NioApi(client: client)));
    await tester.pumpAndSettle();
    expect(find.text('节目加载失败，请检查网络后重试'), findsOneWidget);
    expect(find.text('这个专辑还没有节目'), findsNothing);

    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(requestedPages, [1, 1]);
    expect(find.text('节目加载失败，请检查网络后重试'), findsNothing);
    expect(find.text('节目1'), findsOneWidget);
  });
}
