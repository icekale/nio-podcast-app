import 'package:flutter_test/flutter_test.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/custom_albums.dart';
import 'package:nio_radio/library.dart';
import 'package:nio_radio/personal_radio.dart';
import 'package:nio_radio/player.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime.utc(2026, 12, 25, 23).millisecondsSinceEpoch;
  Album album(
    int id,
    String name, {
    int age = 0,
    int minutes = 3,
    String? category,
  }) => Album(
    id: id,
    name: name,
    imageUrl: '',
    evergreen: false,
    category: category,
    latestEpisode: Episode(
      id: id,
      title: '第$id 集',
      albumId: id,
      albumName: name,
      albumPic: '',
      host: '',
      durationMs: minutes * 60000,
      onlineTime: now - age * Duration.millisecondsPerDay,
      audioUrl: 'https://example.com/$id',
    ),
  );
  const prefs = RadioPreferences(enabled: true, minutes: 15, topics: {'kids'});
  test('Beijing morning ranks recent favorites, local news and topics, pins broadcasts outside the queue', () {
    final city = album(101, '上海城市资讯');
    final live = city.latestEpisode!.copyWith(id: 21, playbackMode: 'live');
    final upcoming = live.copyWith(id: 22, playbackMode: 'upcoming');
    final result = personalRadio(
      albums: [
        album(102, '北京城市资讯'),
        album(103, '早间资讯', age: 8),
        album(104, '随笔'),
        album(105, '音乐'),
        album(106, '童话', category: 'kids'),
        city,
        album(21, '直播'),
        album(22, '预告'),
      ],
      daytime: [city.latestEpisode!, city.latestEpisode!.copyWith(id: 123)],
      cities: {101},
      favorites: [105, 103],
      live: [live],
      upcoming: [upcoming],
      preferences: prefs,
      library: EpisodeLibrary(),
      now: now,
    );
    expect(result.heading, '早间资讯');
    expect(result.episodes.map((e) => e.id), [21, 22, 105, 101, 106, 104]);
    expect(result.recordings, result.episodes.skip(2));
    expect(result.estimatedSeconds, 720);
  });
  test('resumes and speed fit into commute, excludes completed and oversized items', () {
    final long = album(101, '长节目', minutes: 40);
    final done = album(102, '完成');
    final library = EpisodeLibrary()
      ..setRate(2)
      ..recordProgress(
        long.latestEpisode,
        const Duration(minutes: 10),
        const Duration(minutes: 40),
      )
      ..recordProgress(
        done.latestEpisode,
        Duration.zero,
        Duration.zero,
        done: true,
      );
    final result = personalRadio(
      albums: [done, album(103, '超时', minutes: 31), long],
      preferences: prefs,
      library: library,
      now: now,
    );
    expect(result.recordings, [long.latestEpisode]);
    expect(result.estimatedSeconds, 900);
  });
  test(
    'night sounds play once even when switching from the same looping track',
    () async {
      final player = RadioPlayer(skipAudio: true);
      addTearDown(player.dispose);
      HomeSelection mix(int stamp) => personalRadio(
        albums: [customWhiteNoiseAlbum],
        preferences: prefs,
        library: player.library,
        now: stamp,
      );
      expect(mix(now).recordings, isEmpty);
      final night = mix(now - 2 * Duration.millisecondsPerHour);
      expect(night.heading, '深夜陪伴');
      final sound = night.recordings.single;
      await player.playEpisode(sound.copyWith(playbackMode: 'loop-one'));
      expect(player.atStartOf(night.recordings), false);
      await player.playQueue(night.recordings, 0);
      expect(player.atStartOf(night.recordings), true);
      expect(isLoopingEpisode(player.current), false);
      expect(player.atStartOf([sound, sound]), false);
    },
  );
  test(
    'radio preferences survive restart and ignore corrupt options',
    () async {
      SharedPreferences.setMockInitialValues({
        'personalRadio': '{"minutes":-2,"topics":[false,"bad"]}',
      });
      final storage = await SharedPreferences.getInstance();
      expect(RadioPreferences.load(storage).minutes, 30);
      expect(RadioPreferences.load(storage).topics, isEmpty);
      await prefs.save(storage);
      final restored = RadioPreferences.load(storage);
      expect(restored.enabled, true);
      expect(restored.minutes, 15);
      expect(restored.topics, {'kids'});
    },
  );
}
