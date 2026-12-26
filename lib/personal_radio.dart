import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'catalog.dart';
import 'custom_albums.dart';
import 'format.dart';
import 'library.dart';
import 'player.dart';

const commutes = [15, 30, 45, 60];

class RadioPreferences {
  const RadioPreferences({
    this.enabled = false,
    this.minutes = 30,
    this.topics = const {},
  });
  final bool enabled;
  final int minutes;
  final Set<String> topics;

  factory RadioPreferences.load(SharedPreferences prefs) {
    final data = storedMap(prefs, 'personalRadio');
    final topics = data['topics'];
    final minutes = data['minutes'];
    return RadioPreferences(
      enabled: data['enabled'] == true,
      minutes: minutes is int && commutes.contains(minutes) ? minutes : 30,
      topics: {
        for (final (id, _) in topicCategories)
          if (topics is List && topics.contains(id)) id,
      },
    );
  }

  Future<bool> save(SharedPreferences prefs) => prefs.setString(
    'personalRadio',
    jsonEncode({
      'enabled': enabled,
      'minutes': minutes,
      'topics': topics.toList(),
    }),
  );

  RadioPreferences copyWith({
    bool? enabled,
    int? minutes,
    Set<String>? topics,
  }) => RadioPreferences(
    enabled: enabled ?? this.enabled,
    minutes: minutes ?? this.minutes,
    topics: topics ?? this.topics,
  );
}

(String, List<String>, RegExp?) _slot(int hour) => switch (hour) {
  < 6 || >= 22 => ('深夜陪伴', ['audio'], RegExp('夜|睡眠|舒缓|白噪音')),
  < 9 => ('早间资讯', ['news', 'business'], RegExp('早间|早报|早咖啡|城市资讯|财经')),
  < 12 => ('上午新知', ['business', 'culture'], RegExp('科技|知识|商业')),
  < 14 => ('午间放松', ['audio', 'lifestyle'], RegExp('音乐|娱乐|生活')),
  >= 17 && < 20 => (
    '傍晚路上',
    ['news', 'audio', 'lifestyle'],
    RegExp('晚间|晚报|脱口秀|音乐'),
  ),
  _ => ('为你推荐', [], null),
};

HomeSelection personalRadio({
  required List<Album> albums,
  required RadioPreferences preferences,
  required EpisodeLibrary library,
  required int now,
  List<Episode> daytime = const [],
  List<Episode> live = const [],
  List<Episode> upcoming = const [],
  Set<int> cities = const {},
  List<int> favorites = const [],
}) {
  final time = beijingTime(now);
  final (heading, topics, match) = _slot(time.hour);
  final byAlbum = {for (final album in albums) album.id: album};
  final items = [...daytime];
  for (final album in albums) {
    if (!isCustomAlbumId(album.id)) {
      if (album.latestEpisode != null) items.add(album.latestEpisode!);
    } else if (time.hour < 6 || time.hour >= 22) {
      final day = time.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      final sound =
          customWhiteNoiseEpisodes[day % customWhiteNoiseEpisodes.length];
      items.add(sound.copyWith(playbackMode: 'once'));
    }
  }
  final pinned = [...live, ...upcoming];
  final seen = {for (final item in pinned) item.id};
  final candidates = <({Episode item, int seconds, int score})>[];
  for (final item in items) {
    if (item.audioUrl.isEmpty ||
        item.isLive ||
        item.isUpcoming ||
        isLoopingEpisode(item) ||
        !seen.add(item.id))
      continue;
    final entry = library.progress(item.id);
    if (entry?.done == true) continue;
    final album = byAlbum[item.albumId];
    final local = cities.contains(item.albumId);
    final favorite = favorites.contains(item.albumId);
    final name = album?.name ?? item.albumName;
    if (!local && !favorite && isCityChannel(name)) continue;
    final category = album == null
        ? null
        : album.category ?? categorizeAlbum(album);
    final age = (now - item.onlineTime) / Duration.millisecondsPerDay;
    final noise = isCustomAlbumId(item.albumId);
    if (!noise && age > 7 && (local || category == 'news')) continue;
    if (!noise && !favorite && age > 30) continue;
    final fresh = age < 2 || noise;
    final score =
        (favorite && fresh ? 16 : 0) +
        (local ? 10 : 0) +
        (preferences.topics.contains(category) ? 8 : 0) +
        (favorite ? 4 : 0) +
        (fresh ? 4 : 0) +
        (noise || topics.contains(category) ? 3 : 0) +
        (match?.hasMatch(name) == true ? 4 : 0);
    final resume = entry != null && canResume(entry.position, entry.duration);
    final remaining = resume
        ? (entry.duration - entry.position).inMilliseconds
        : item.durationMs;
    final seconds = (remaining / 1000 / library.speed).ceil();
    if (seconds > 0)
      candidates.add((item: item, seconds: seconds, score: score));
  }
  candidates.sort((a, b) {
    final order = b.score.compareTo(a.score);
    return order != 0 ? order : b.item.onlineTime.compareTo(a.item.onlineTime);
  });
  final queue = <Episode>[];
  final used = <int>{};
  final budget = preferences.minutes * 60;
  var total = 0;
  for (final candidate in candidates) {
    if (total + candidate.seconds > budget || !used.add(candidate.item.albumId))
      continue;
    queue.add(candidate.item);
    total += candidate.seconds;
    if (budget - total < 30) break;
  }
  return HomeSelection(
    heading: heading,
    episodes: [...pinned, ...queue],
    recordings: queue,
    estimatedSeconds: total,
  );
}

class RadioOptions extends StatelessWidget {
  const RadioOptions({
    super.key,
    required this.preferences,
    required this.seconds,
    required this.onChange,
  });
  final RadioPreferences preferences;
  final int seconds;
  final ValueChanged<RadioPreferences> onChange;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DropdownButton<int>(
            value: preferences.minutes,
            items: [
              for (final value in commutes)
                DropdownMenuItem(value: value, child: Text('通勤 $value 分钟')),
            ],
            onChanged: (value) =>
                onChange(preferences.copyWith(minutes: value)),
          ),
          Text('预计收听 ${formatClock(seconds)}'),
        ],
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(
          preferences.topics.isEmpty
              ? '内容偏好'
              : '内容偏好 · ${preferences.topics.length}',
        ),
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final (id, label) in topicCategories)
                FilterChip(
                  label: Text(label),
                  selected: preferences.topics.contains(id),
                  onSelected: (selected) {
                    final topics = {...preferences.topics};
                    if (selected) {
                      topics.add(id);
                    } else {
                      topics.remove(id);
                    }
                    onChange(preferences.copyWith(topics: topics));
                  },
                ),
            ],
          ),
        ],
      ),
    ],
  );
}
