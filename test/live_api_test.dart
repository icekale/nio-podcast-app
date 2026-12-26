import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/catalog.dart';

Map<String, dynamic> _broadcast({
  Object? audioId = 7,
  String audioName = '特别节目',
  Object? liveState = 1,
  Object? liveAddress = 'http://cdn.example/radio.m3u8?channel=1',
  Object? liveStartTime,
  Object? liveDuration = 3600000,
  Object? isReplay = 0,
  Object? audioPic = 'https://cdn.example/live.jpg',
  String? albumPic = 'https://cdn.example/album.jpg',
  String? aacPlayUrl192 = 'http://cdn.example/trailer.aac',
  required int now,
}) {
  return {
    'audioId': ?audioId,
    'audioName': audioName,
    'albumId': 5,
    'albumName': 'NIO Radio',
    'albumPic': ?albumPic,
    'audioPic': ?audioPic,
    'host': ['主播'],
    'duration': 3600000,
    'onlineTime': 123,
    'liveState': liveState,
    'liveAddress': liveAddress,
    'liveStartTime': liveStartTime ?? now - 60000,
    'liveDuration': liveDuration,
    'isReplay': isReplay,
    'aacPlayUrl192': ?aacPlayUrl192,
  };
}

Episode _recording(int id, {String title = '节目', String playbackMode = ''}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '专辑',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 1,
      audioUrl: 'https://cdn.example/$id.m4a',
      playbackMode: playbackMode,
    );

Episode _live(int id, {String title = '直播'}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: 'NIO Radio',
      albumPic: '',
      host: '',
      durationMs: 0,
      onlineTime: 0,
      audioUrl: 'https://cdn.example/live$id.m3u8',
      playbackMode: 'live',
    );

void main() {
  final now = DateTime.utc(2026, 12, 25, 8).millisecondsSinceEpoch;

  group('splitRadioList', () {
    test('separates live streams from recordings and keeps replay audio', () {
      final broadcast = _broadcast(now: now);
      final result = splitRadioList([
        {
          'audioId': 8,
          'audioName': '直播回放',
          'albumId': 5,
          'aacPlayUrl192': 'http://cdn.example/replay.m4a',
        },
        broadcast,
        {
          ...broadcast,
          'audioId': 9,
          'isReplay': 1,
          'audioName': '现场回顾',
          'aacPlayUrl192': 'http://cdn.example/replay2.m4a',
        },
        {...broadcast, 'audioId': 10, 'liveStartTime': now + 60000, 'aacPlayUrl192': null},
        {...broadcast, 'audioId': 11, 'liveStartTime': now - 7200000, 'aacPlayUrl192': null},
        {...broadcast, 'audioId': 12, 'liveState': 'ended', 'aacPlayUrl192': null},
      ], now: now);

      expect(result.liveEpisodes, hasLength(1));
      final live = result.liveEpisodes.single;
      expect(live.id, 7);
      expect(live.title, '特别节目');
      expect(live.albumPic, 'https://cdn.example/live.jpg');
      expect(live.audioUrl, 'https://cdn.example/radio.m3u8?channel=1');
      expect(live.playbackMode, 'live');
      expect(live.isLive, isTrue);
      expect(live.liveAddress, 'http://cdn.example/radio.m3u8?channel=1');
      expect(live.liveState, '1');
      expect(live.liveStartTime, now - 60000);
      expect(live.liveDuration, 3600000);
      expect(live.isReplay, isFalse);
      expect(live.host, '主播');

      expect(result.episodes.map((episode) => episode.title), ['直播回放', '现场回顾']);
      expect(result.episodes.first.id, 8);
      expect(result.episodes.first.audioUrl, 'https://cdn.example/replay.m4a');
      expect(result.episodes.first.isLive, isFalse);
      // Replays keep the broadcast artwork and their own recording audio.
      expect(result.episodes[1].albumPic, 'https://cdn.example/live.jpg');
      expect(result.upcoming.single.id, 10);
      expect(result.upcoming.single.audioUrl, isEmpty);
      expect(result.episodes[1].audioUrl, 'https://cdn.example/replay2.m4a');
      expect(result.episodes[1].isReplay, isTrue);
      expect(result.episodes[1].isLive, isFalse);
    });

    test('uses audio artwork for live programs and falls back to album artwork', () {
      final result = splitRadioList([
        _broadcast(audioId: 13, audioPic: null, now: now),
        {
          'audioId': 14,
          'audioName': '专辑封面直播',
          'albumPic': 'https://cdn.example/album-only.jpg',
          'liveAddress': 'https://cdn.example/live.aac',
        },
      ], now: now);

      expect(result.liveEpisodes, hasLength(2));
      expect(result.liveEpisodes[0].albumPic, 'https://cdn.example/album.jpg');
      expect(result.liveEpisodes[1].albumPic, 'https://cdn.example/album-only.jpg');
      expect(result.liveEpisodes[1].audioUrl, 'https://cdn.example/live.aac');
    });

    test('keeps active live streams with missing audio so the UI can disable them', () {
      final result = splitRadioList([
        {
          'audioId': 15,
          'audioName': '暂无音源直播',
          'liveState': 'live',
          'liveStartTime': now - 1000,
          'liveDuration': 3600000,
        },
        {
          'audioId': 16,
          'audioName': '无音源未知状态',
          'liveState': 1,
          'liveStartTime': 0,
          'liveDuration': 0,
        },
        {
          'audioId': 17,
          'audioName': '仅状态直播',
          'liveState': 'LIVE',
        },
        {
          'audioId': 18,
          'audioName': '非法地址',
          'liveState': 'live',
          'liveAddress': 'rtmp://cdn.example/live',
        },
      ], now: now);

      expect(result.liveEpisodes.map((episode) => episode.title), ['暂无音源直播', '仅状态直播', '非法地址']);
      expect(result.liveEpisodes[0].audioUrl, '');
      expect(result.liveEpisodes[0].albumPic, '');
      expect(result.liveEpisodes[1].audioUrl, '');
      expect(result.liveEpisodes[2].audioUrl, '');
      expect(result.episodes, isEmpty);
    });

    test('maps string, missing and invalid live ids to stable negative integers and dedupes', () {
      final seconds = now ~/ 1000 - 60;
      final first = splitRadioList([
        {
          'audioId': 'live-abc',
          'audioName': '字符串直播',
          'liveAddress': {'hlsUrl': '//cdn.example/live.m3u8'},
          'liveStartTime': seconds,
          'liveDuration': 3600,
        },
        {
          'audioName': '无编号直播',
          'liveState': 'live',
          'liveStartTime': now - 1000,
        },
        {
          'audioName': '另一场无编号直播',
          'liveState': 'live',
          'liveStartTime': now - 1000,
        },
        {
          'audioId': 0,
          'audioName': '零编号直播',
          'liveState': 'live',
          'liveStartTime': now - 1000,
        },
        // Duplicates of the string id, the fallback key and the zero id collapse.
        {
          'audioId': 'live-abc',
          'audioName': '字符串直播重复',
          'liveAddress': 'https://cdn.example/duplicate.m3u8',
          'liveStartTime': seconds,
          'liveDuration': 3600,
        },
        {
          'audioName': '无编号直播',
          'liveState': 'live',
          'liveStartTime': now - 1000,
        },
        {
          'audioId': 0,
          'audioName': '零编号直播',
          'liveState': 'live',
          'liveStartTime': now - 1000,
        },
      ], now: now);
      final second = splitRadioList([
        {
          'audioId': 'live-abc',
          'audioName': '字符串直播',
          'liveAddress': {'hlsUrl': '//cdn.example/live.m3u8'},
          'liveStartTime': seconds,
          'liveDuration': 3600,
        },
      ], now: now);

      expect(first.liveEpisodes, hasLength(4));
      expect(first.liveEpisodes.map((episode) => episode.title), [
        '字符串直播重复',
        '无编号直播',
        '另一场无编号直播',
        '零编号直播',
      ]);
      final ids = first.liveEpisodes.map((episode) => episode.id).toList();
      expect(ids.every((id) => id < 0), isTrue, reason: '$ids');
      expect(ids.toSet(), hasLength(4), reason: 'distinct invalid ids must not collide: $ids');
      // Same live id is stable across refreshes.
      expect(first.liveEpisodes.first.id, second.liveEpisodes.single.id);
      // Seconds are scaled to milliseconds, and // addresses upgrade to https.
      final stringLive = first.liveEpisodes.first;
      expect(stringLive.audioUrl, 'https://cdn.example/duplicate.m3u8');
      expect(stringLive.liveAddress, 'https://cdn.example/duplicate.m3u8');
      expect(stringLive.liveStartTime, seconds);
      expect(second.liveEpisodes.single.audioUrl, 'https://cdn.example/live.m3u8');
    });

    test('dedupes numeric live ids like Web and keeps the first position', () {
      final result = splitRadioList([
        _broadcast(audioId: 7, audioName: '第一场', now: now),
        _broadcast(audioId: 7, audioName: '第二场', now: now),
      ], now: now);

      expect(result.liveEpisodes, hasLength(1));
      expect(result.liveEpisodes.single.id, 7);
      expect(result.liveEpisodes.single.title, '第二场');
    });
  });

  test('NioApi.fetchDaytimeEpisodes returns recordings and live streams using serverTime', () async {
    final serverTime = now + const Duration(days: 10).inMilliseconds;
    final client = MockClient((request) async {
      expect(request.url.toString(), daytimeUrl);
      return http.Response(
        jsonEncode({
          'serverTime': serverTime,
          'result': [
            {
              'audioId': 1,
              'audioName': '推荐',
              'albumId': 5,
              'audioPic': 'https://cdn.example/p.png',
              'mp3PlayUrl64': 'https://cdn.example/a.mp3',
            },
            {
              'audioId': 'live-fixed',
              'audioName': '固定服务器时间直播',
              'liveState': 'live',
              'liveAddress': 'https://cdn.example/fixed.m3u8',
              'liveStartTime': serverTime - 1000,
              'liveDuration': 3600000,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final result = await NioApi(client: client).fetchDaytimeEpisodes();
    expect(result.episodes.single.title, '推荐');
    expect(result.episodes.single.albumPic, 'https://cdn.example/p.png');
    expect(result.episodes.single.isLive, isFalse);
    expect(result.liveEpisodes.single.title, '固定服务器时间直播');
    expect(result.liveEpisodes.single.id, stableLiveId('live-fixed'));
    expect(result.liveEpisodes.single.id, lessThan(0));
    expect(result.liveEpisodes.single.audioUrl, 'https://cdn.example/fixed.m3u8');
  });

  group('mergeDaytime', () {
    test('pins live items first and excludes them from the playback queue', () {
      final fallback = HomeSelection(heading: '今日更新', episodes: [_recording(1, title: '目录一'), _recording(2, title: '目录二')]);
      final liveA = _live(-101, title: '直播一');
      final liveB = _live(-102, title: '直播二');
      final merged = mergeDaytime(fallback, [_recording(3, title: '日间')], liveEpisodes: [liveA, liveB]);

      expect(merged.heading, '日间');
      expect(merged.episodes.map((episode) => episode.title), ['直播一', '直播二', '日间', '目录一', '目录二']);
      expect(merged.recordings.map((episode) => episode.title), ['日间', '目录一', '目录二']);
      expect(merged.recordings.any((episode) => episode.isLive), isFalse);
    });

    test('keeps the fallback list when daytime is empty and still pins live items', () {
      final fallback = HomeSelection(heading: '最新更新', episodes: [_recording(1, title: '目录一')]);
      final live = _live(-101, title: '直播');
      final merged = mergeDaytime(fallback, const [], liveEpisodes: [live]);

      expect(merged.heading, '最新更新');
      expect(merged.episodes.map((episode) => episode.title), ['直播', '目录一']);
      expect(merged.recordings.map((episode) => episode.title), ['目录一']);
    });

    test('drops live items from the queue even when they leak into daytime or fallback', () {
      final fallback = HomeSelection(heading: '今日更新', episodes: [_recording(1), _live(-101, title: '旧直播')]);
      final live = _live(-101, title: '新直播');
      final leakedLive = _live(-102, title: '混入日间');
      final merged = mergeDaytime(fallback, [_recording(3), leakedLive], liveEpisodes: [live]);

      expect(merged.episodes.map((episode) => episode.title), ['新直播', '节目', '节目']);
      expect(merged.episodes.any((episode) => episode.title == '混入日间'), isFalse);
      expect(merged.recordings.every((episode) => !episode.isLive), isTrue);
      expect(merged.recordings.map((episode) => episode.id), [3, 1]);
    });
  });
}
