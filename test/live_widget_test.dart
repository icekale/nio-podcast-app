import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/format.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:nio_radio/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
const _daytimeOnlineTime = 1700000000000;

Map<String, dynamic> _catalog(int nowMs) => {
      'generatedAt': nowMs,
      'albums': [
        {
          'id': 5,
          'name': '资讯充电站',
          'imageUrl': '',
          'category': 'news',
          'latestEpisode': {
            'id': 11,
            'title': '目录节目',
            'albumId': 5,
            'albumName': '资讯充电站',
            'albumPic': '',
            'host': '',
            'duration': 60000,
            'onlineTime': nowMs,
            'audioUrl': 'https://cdn.example/catalog.m4a',
          },
        },
      ],
    };

Map<String, dynamic> _recording(int id, String title) => {
      'audioId': id,
      'audioName': title,
      'albumId': 7,
      'albumName': '日间专辑',
      'audioPic': '',
      'duration': 120000,
      'onlineTime': _daytimeOnlineTime,
      'aacPlayUrl192': 'https://cdn.example/$id.m4a',
    };

Map<String, dynamic> _liveItem(
  Object? id,
  String title, {
  required int now,
  String? address = 'https://cdn.example/live.m3u8',
  Object? state = 1,
  int? start,
  int? duration,
  int? itemDuration = 3600000,
  int? onlineTime = _daytimeOnlineTime,
}) {
  return {
    'audioId': ?id,
    'audioName': title,
    'albumId': 0,
    'albumName': 'NIO Radio',
    'audioPic': '',
    'duration': itemDuration,
    'onlineTime': onlineTime,
    'liveState': state,
    'liveAddress': ?address,
    'liveStartTime': start ?? now - 60000,
    'liveDuration': duration ?? 3600000,
    'isReplay': 0,
  };
}

Map<String, dynamic> _payload(int now, {List<Map<String, dynamic>> episodes = const [], List<Map<String, dynamic>> live = const []}) => {
      'serverTime': now,
      'result': [...episodes, ...live],
    };

http.Response _ok(Map<String, dynamic> payload) => http.Response(jsonEncode(payload), 200, headers: _jsonHeaders);

class _DaytimeServer {
  _DaytimeServer(this.responses);
  final List<http.Response Function()> responses;
  var calls = 0;

  Future<http.Response> handle() async {
    final index = calls < responses.length ? calls : responses.length - 1;
    calls++;
    return responses[index]();
  }
}

http.Client _client(int nowMs, _DaytimeServer daytime) {
  return MockClient((request) async {
    if (request.url.toString() == daytimeUrl) return daytime.handle();
    return _ok(_catalog(nowMs));
  });
}

Future<void> _pumpApp(WidgetTester tester, {required http.Client client, required RadioPlayer player}) async {
  await tester.pumpWidget(NioRadioApp(api: NioApi(client: client), player: player));
  await tester.pumpAndSettle();
}

Episode _live({int id = -101, String title = '直播', String audioUrl = 'https://cdn.example/live.m3u8'}) => Episode(
      id: id,
      title: title,
      albumId: 0,
      albumName: 'NIO Radio',
      albumPic: '',
      host: '',
      durationMs: 0,
      onlineTime: 0,
      audioUrl: audioUrl,
      playbackMode: 'live',
      liveAddress: audioUrl,
    );


/// Drives live failure/retry UI without just_audio's streams, which do not
/// complete under the widget tester's fake async clock.
class _LiveStubPlayer extends RadioPlayer {
  _LiveStubPlayer() : super(skipAudio: true);

  Episode? _live;
  LivePlaybackStatus _status = LivePlaybackStatus.idle;
  var failNext = true;
  var retries = 0;

  @override
  Episode? get liveEpisode => _live;
  @override
  LivePlaybackStatus get liveStatus => _status;
  @override
  bool get isLive => _live != null;
  @override
  bool get liveFailed => _live != null && _status == LivePlaybackStatus.failed;
  @override
  bool get livePlaying => _live != null && _status == LivePlaybackStatus.playing;

  @override
  Future<void> playLive(Episode episode) async {
    _live = episode;
    await retryLive();
  }

  @override
  Future<void> retryLive() async {
    retries++;
    _status = LivePlaybackStatus.connecting;
    notifyListeners();
    _status = failNext ? LivePlaybackStatus.failed : LivePlaybackStatus.playing;
    failNext = false;
    notifyListeners();
  }

  @override
  Future<void> stopLive() async {
    _live = null;
    _status = LivePlaybackStatus.idle;
    notifyListeners();
  }

  @override
  void updateLiveEpisode(Episode episode) {
    if (_live?.id != episode.id) return;
    _live = episode;
    notifyListeners();
  }
}

Widget _sheetHost(RadioPlayer player) {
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
        onRemove: (_) async {},
        onPlayNext: (_) {},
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('home pins live items first, styles LIVE badges and disables missing audio', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, episodes: [_recording(2, '日间节目')], live: [
            _liveItem(3, '特别现场', now: now, itemDuration: 3600000),
            _liveItem('live-abc', '字符串现场', now: now, address: 'https://cdn.example/string.m3u8'),
            // Duplicate invalid id must collapse into the same live row.
            _liveItem('live-abc', '字符串现场', now: now, address: 'https://cdn.example/string.m3u8'),
            _liveItem(5, '暂无音源现场', now: now, address: null, state: 'live'),
            _liveItem(6, '未开始直播', now: now, start: now + 60000, address: null),
          ])),
    ]);
    final player = RadioPlayer(skipAudio: true);
    await _pumpApp(tester, client: _client(now, server), player: player);

    final rows = tester.widgetList<EpisodeRow>(find.byType(EpisodeRow)).toList();
    expect(rows.map((row) => row.episode.title), ['特别现场', '字符串现场', '暂无音源现场', '未开始直播', '日间节目', '目录节目']);
    expect(find.byTooltip('加入日历'), findsOneWidget);
    expect(find.byKey(const Key('live-badge')), findsNWidgets(3));

    final palette = NioPalette(Brightness.light);
    final badgeFinder = find.byKey(const Key('live-badge')).first;
    final badge = tester.widget<Container>(badgeFinder);
    expect(badge.padding, const EdgeInsets.symmetric(horizontal: 5.1, vertical: 1.6));
    final decoration = badge.decoration as BoxDecoration;
    expect(decoration.color, palette.danger);
    expect(decoration.borderRadius, BorderRadius.circular(4));
    final badgeText = tester.widget<Text>(find.descendant(of: badgeFinder, matching: find.text('LIVE')));
    expect(badgeText.style?.fontSize, 10.88);
    expect(badgeText.style?.height, 1.15);
    expect(badgeText.style?.fontWeight, FontWeight.w700);
    expect(badgeText.style?.letterSpacing, 0.44);
    expect(badgeText.style?.color, palette.surface);
    expect(tester.getRect(find.text('特别现场')).left - tester.getRect(badgeFinder).right, closeTo(7, 0.01));

    // Live rows hide duration/date/progress; recordings keep them.
    final liveRow = find.ancestor(of: find.text('特别现场'), matching: find.byType(EpisodeRow));
    expect(find.descendant(of: liveRow, matching: find.byIcon(Icons.schedule)), findsNothing);
    expect(find.descendant(of: liveRow, matching: find.text(formatDuration(3600000))), findsNothing);
    expect(find.descendant(of: liveRow, matching: find.text(formatDate(_daytimeOnlineTime))), findsNothing);
    expect(find.descendant(of: liveRow, matching: find.text('暂无音源')), findsNothing);

    final recordingRow = find.ancestor(of: find.text('日间节目'), matching: find.byType(EpisodeRow));
    expect(find.descendant(of: recordingRow, matching: find.byIcon(Icons.schedule)), findsOneWidget);
    expect(find.descendant(of: recordingRow, matching: find.text('2:00')), findsOneWidget);
    expect(find.descendant(of: recordingRow, matching: find.text(formatDate(_daytimeOnlineTime))), findsOneWidget);
    expect(find.descendant(of: recordingRow, matching: find.byKey(const Key('live-badge'))), findsNothing);

    // A live row with no stream shows 暂无音源, dims and ignores taps.
    final noAudioRow = find.ancestor(of: find.text('暂无音源现场'), matching: find.byType(EpisodeRow));
    expect(find.descendant(of: noAudioRow, matching: find.text('暂无音源')), findsOneWidget);
    final opacity = tester.widget<Opacity>(find.descendant(of: noAudioRow, matching: find.byType(Opacity)));
    expect(opacity.opacity, 0.45);
    final ink = tester.widget<InkWell>(find.descendant(of: noAudioRow, matching: find.byType(InkWell)));
    expect(ink.onTap, isNull);
    await Scrollable.ensureVisible(
      tester.element(find.text('暂无音源现场')),
      alignment: 0.75,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('暂无音源现场'));
    await tester.pumpAndSettle();
    expect(player.liveEpisode, isNull);
    expect(player.current, isNull);

    // "全部播放" queues only recordings and never includes live items.
    await tester.tap(find.text('全部播放'));
    await tester.pumpAndSettle();
    expect(player.current?.title, '日间节目');
    expect(player.queue.map((episode) => episode.title), ['日间节目', '目录节目']);
    expect(player.queue.every((episode) => !episode.isLive), isTrue);

    // A string live id maps to its stable negative id and plays the right row.
    await tester.ensureVisible(find.text('字符串现场'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字符串现场'));
    await tester.pumpAndSettle();
    expect(player.liveEpisode?.id, stableLiveId('live-abc'));
    expect(player.liveEpisode?.title, '字符串现场');
  });

  testWidgets('live mini player shows 正在直播, hides progress, and stops back to the recording', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, episodes: [_recording(2, '日间节目')], live: [
            _liveItem(3, '特别现场', now: now),
          ])),
    ]);
    final player = RadioPlayer(skipAudio: true);
    await _pumpApp(tester, client: _client(now, server), player: player);

    await tester.tap(find.text('全部播放'));
    await tester.pumpAndSettle();
    expect(player.current?.title, '日间节目');
    expect(player.playing, isTrue);

    await tester.tap(find.text('特别现场'));
    await tester.pumpAndSettle();
    expect(player.liveEpisode?.title, '特别现场');
    expect(player.liveStatus, LivePlaybackStatus.playing);
    expect(player.playing, isFalse);
    expect(player.current?.title, '日间节目');

    final mini = find.byType(MiniPlayerBar);
    expect(find.descendant(of: mini, matching: find.text('正在直播')), findsOneWidget);
    expect(find.byTooltip('停止直播'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(find.byTooltip('打开播放列表'), findsNothing);

    final liveRow = find.ancestor(of: find.text('特别现场'), matching: find.byType(EpisodeRow));
    expect(tester.widget<EpisodeRow>(liveRow).active, isTrue);
    final recordingRow = find.ancestor(of: find.text('日间节目'), matching: find.byType(EpisodeRow));
    expect(tester.widget<EpisodeRow>(recordingRow).active, isFalse);

    await tester.tap(find.byTooltip('停止直播'));
    await tester.pumpAndSettle();
    expect(player.liveEpisode, isNull);
    expect(player.liveStatus, LivePlaybackStatus.idle);
    expect(player.current?.title, '日间节目');
    expect(player.playing, isFalse);
    expect(find.text('正在直播'), findsNothing);
    expect(find.byTooltip('停止直播'), findsNothing);
    expect(find.descendant(of: find.byType(MiniPlayerBar), matching: find.text('日间节目')), findsOneWidget);
    expect(find.descendant(of: find.byType(MiniPlayerBar), matching: find.byTooltip('播放')), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byTooltip('打开播放列表'), findsOneWidget);
    expect(tester.widget<EpisodeRow>(liveRow).active, isFalse);
  });

  testWidgets('live mini player reports failure and reconnects on 重试', (tester) async {
    final player = _LiveStubPlayer();
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, live: [_liveItem(3, '特别现场', now: now)])),
    ]);
    await _pumpApp(tester, client: _client(now, server), player: player);

    await tester.tap(find.text('特别现场'));
    await tester.pumpAndSettle();
    expect(player.liveStatus, LivePlaybackStatus.failed);
    expect(find.text('直播连接失败'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
    expect(find.descendant(of: find.byType(MiniPlayerBar), matching: find.text('连接失败')), findsOneWidget);
    expect(find.byTooltip('停止直播'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    expect(player.retries, 2);
    expect(player.liveStatus, LivePlaybackStatus.playing);
    expect(find.descendant(of: find.byType(MiniPlayerBar), matching: find.text('正在直播')), findsOneWidget);
    expect(find.text('直播连接失败'), findsNothing);
    expect(find.text('重试'), findsNothing);

    await tester.tap(find.byTooltip('停止直播'));
    await tester.pumpAndSettle();
    expect(player.liveEpisode, isNull);
    expect(find.byType(MiniPlayerBar), findsNothing);
  });

  testWidgets('queue sheet offers episode-end sleep for recordings', (tester) async {
    final normal = RadioPlayer(skipAudio: true);
    await tester.pumpWidget(_sheetHost(normal));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('睡眠定时'));
    await tester.pumpAndSettle();
    expect(find.text('本集结束'), findsOneWidget);
  });

  testWidgets('queue sheet hides the episode-end sleep option while live is playing', (tester) async {
    final live = RadioPlayer(skipAudio: true);
    await live.playLive(_live());
    await tester.pumpWidget(_sheetHost(live));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('睡眠定时'));
    await tester.pumpAndSettle();
    expect(find.text('本集结束'), findsNothing);
    expect(find.text('15 分钟'), findsOneWidget);
  });

  testWidgets('daytime list refreshes every 60 seconds, pins new live items and stops removed ones', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, episodes: [_recording(2, '日间节目')])),
      () => _ok(_payload(now, live: [_liveItem(3, '特别现场', now: now)])),
      () => _ok(_payload(now)),
    ]);
    final player = RadioPlayer(skipAudio: true);
    await _pumpApp(tester, client: _client(now, server), player: player);
    expect(server.calls, 1);
    expect(find.byKey(const Key('live-badge')), findsNothing);

    await tester.pump(daytimeRefreshInterval);
    await tester.pumpAndSettle();
    expect(server.calls, 2);
    expect(find.byKey(const Key('live-badge')), findsOneWidget);
    expect(find.text('特别现场'), findsOneWidget);
    // A live-only refresh keeps the previous daytime recordings.
    expect(find.text('日间节目'), findsWidgets);

    await tester.tap(find.text('全部播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('特别现场'));
    await tester.pumpAndSettle();
    expect(player.liveStatus, LivePlaybackStatus.playing);
    expect(find.text('正在直播'), findsOneWidget);

    await tester.pump(daytimeRefreshInterval);
    await tester.pumpAndSettle();
    expect(server.calls, 3);
    expect(find.byKey(const Key('live-badge')), findsNothing);
    expect(player.liveEpisode, isNull);
    expect(player.current?.title, '日间节目');
    expect(find.descendant(of: find.byType(MiniPlayerBar), matching: find.text('日间节目')), findsOneWidget);
    expect(find.text('正在直播'), findsNothing);
  });

  testWidgets('resuming the app refreshes the daytime list', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, episodes: [_recording(2, '日间节目')])),
      () => _ok(_payload(now, live: [_liveItem(3, '特别现场', now: now)])),
    ]);
    final player = RadioPlayer(skipAudio: true);
    await _pumpApp(tester, client: _client(now, server), player: player);
    expect(server.calls, 1);
    expect(find.byKey(const Key('live-badge')), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(server.calls, 2);
    expect(find.byKey(const Key('live-badge')), findsOneWidget);
    expect(find.text('特别现场'), findsOneWidget);
  });

  testWidgets('a failed daytime refresh keeps the current list and live item', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, episodes: [_recording(2, '日间节目')], live: [_liveItem(3, '特别现场', now: now)])),
      () => http.Response('offline', 500),
    ]);
    final player = RadioPlayer(skipAudio: true);
    await _pumpApp(tester, client: _client(now, server), player: player);
    expect(find.byKey(const Key('live-badge')), findsOneWidget);
    expect(find.text('日间节目'), findsWidgets);

    await tester.pump(daytimeRefreshInterval);
    await tester.pumpAndSettle();
    expect(server.calls, 2);
    expect(find.byKey(const Key('live-badge')), findsOneWidget);
    expect(find.text('特别现场'), findsOneWidget);
    expect(find.text('日间节目'), findsWidgets);
  });

  testWidgets('home top bar swaps continue for a live stop action when scrolled', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final server = _DaytimeServer([
      () => _ok(_payload(now, episodes: [_recording(2, '日间节目')], live: [_liveItem(3, '特别现场', now: now)])),
    ]);
    final player = RadioPlayer(skipAudio: true);
    await _pumpApp(tester, client: _client(now, server), player: player);
    await tester.tap(find.text('全部播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('特别现场'));
    await tester.pumpAndSettle();

    await tester.fling(find.byType(CustomScrollView), const Offset(0, -800), 2000);
    await tester.pumpAndSettle();
    final stop = find.widgetWithText(TextButton, '直播中 · 停止', skipOffstage: false);
    expect(stop, findsOneWidget);
    expect(find.widgetWithText(TextButton, '▶ 继续播放', skipOffstage: false), findsNothing);
    final style = tester.widget<TextButton>(stop).style!;
    expect(style.foregroundColor!.resolve({}), NioPalette(Brightness.light).danger);
    expect(player.liveStatus, LivePlaybackStatus.playing);
  });
}
