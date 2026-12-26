import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

const _favoritesKey = 'favorites';
const _laterKey = 'later';
const _historyKey = 'history';
const _playbackKey = 'playback';
const _albumsSeenAtKey = 'albums_seen_at';
const catalogCacheKey = 'catalog_cache';
const daytimeCacheKey = 'daytime_cache';

/// Last successfully loaded catalog, so cold start can render the home screen
/// while the network refresh runs.
Catalog? loadCachedCatalog(SharedPreferences prefs) {
  final raw = prefs.getString(catalogCacheKey);
  if (raw == null) return null;
  try {
    final json = jsonDecode(raw);
    if (json is! Map) return null;
    return Catalog.fromJson(Map<String, dynamic>.from(json));
  } catch (_) {
    return null;
  }
}

Future<void> saveCachedCatalog(SharedPreferences prefs, Catalog catalog) =>
    prefs.setString(catalogCacheKey, jsonEncode(catalog.toJson()));

/// Last successfully loaded daytime recordings and still-active live streams.
DaytimeEpisodes? loadCachedDaytime(SharedPreferences prefs) {
  final raw = prefs.getString(daytimeCacheKey);
  if (raw == null) return null;
  try {
    final json = jsonDecode(raw);
    if (json is! Map) return null;
    List<Episode> read(String key) => [
          for (final item in (json[key] as List? ?? const []))
            if (item is Map) Episode.fromJson(Map<String, dynamic>.from(item)),
        ];
    final now = DateTime.now().millisecondsSinceEpoch;
    return (
      episodes: read('episodes'),
      upcoming: read('upcoming').where((e) => e.isUpcoming && e.liveStartTime > now).toList(),
      liveEpisodes: read('liveEpisodes').where((episode) => isLiveEpisodeActive(episode, now: now)).toList(),
    );
  } catch (_) {
    return null;
  }
}

Future<void> saveCachedDaytime(
  SharedPreferences prefs, {
  required List<Episode> episodes,
  required List<Episode> liveEpisodes,
  List<Episode> upcoming = const [],
}) {
  return prefs.setString(
    daytimeCacheKey,
    jsonEncode({
      'episodes': [for (final episode in episodes) episode.toJson()],
      'upcoming': [for (final episode in upcoming) episode.toJson()],
      'liveEpisodes': [for (final episode in liveEpisodes) episode.toJson()],
    }),
  );
}

List<int> loadFavorites(SharedPreferences prefs) =>
    (prefs.getStringList(_favoritesKey) ?? const []).map(int.parse).toList();

Future<void> saveFavorites(SharedPreferences prefs, List<int> ids) =>
    prefs.setStringList(_favoritesKey, [for (final id in ids) '$id']);

/// 上次查看「专辑收藏」的时间（毫秒）。0 表示从未打开过。
int loadAlbumsSeenAt(SharedPreferences prefs) {
  try {
    final value = prefs.getInt(_albumsSeenAtKey);
    if (value == null || value <= 0) return 0;
    return value;
  } catch (_) {
    return 0;
  }
}

Future<void> saveAlbumsSeenAt(SharedPreferences prefs, int timestamp) =>
    prefs.setInt(_albumsSeenAtKey, timestamp > 0 ? timestamp : 0);

List<Episode> loadLater(SharedPreferences prefs) => _loadEpisodes(prefs, _laterKey);

Future<void> saveLater(SharedPreferences prefs, List<Episode> episodes) => _saveEpisodes(prefs, _laterKey, episodes);

List<Episode> loadHistory(SharedPreferences prefs) => _loadEpisodes(prefs, _historyKey);

Future<void> saveHistory(SharedPreferences prefs, List<Episode> episodes) => _saveEpisodes(prefs, _historyKey, episodes);

List<Episode> _loadEpisodes(SharedPreferences prefs, String key) => [
      for (final raw in prefs.getStringList(key) ?? const <String>[])
        Episode.fromJson(jsonDecode(raw) as Map<String, dynamic>),
    ];

Future<void> _saveEpisodes(SharedPreferences prefs, String key, List<Episode> episodes) =>
    prefs.setStringList(key, [for (final episode in episodes) jsonEncode(episode.toJson())]);

class SavedPlayback {
  const SavedPlayback({required this.queue, required this.index, required this.position, required this.duration});

  final List<Episode> queue;
  final int index;
  final Duration position;
  final Duration duration;
}

SavedPlayback? loadPlayback(SharedPreferences prefs) {
  final raw = prefs.getString(_playbackKey);
  if (raw == null) return null;
  try {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final queue = [for (final item in json['queue'] as List) Episode.fromJson(Map<String, dynamic>.from(item))];
    final index = (json['index'] as num?)?.toInt() ?? -1;
    if (queue.isEmpty || index < 0 || index >= queue.length) return null;
    return SavedPlayback(
      queue: queue,
      index: index,
      position: Duration(milliseconds: (json['positionMs'] as num?)?.toInt() ?? 0),
      duration: Duration(milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0),
    );
  } catch (_) {
    return null;
  }
}

Future<void> savePlayback(
  SharedPreferences prefs, {
  required List<Episode> queue,
  required int index,
  required int positionMs,
  required int durationMs,
}) {
  return prefs.setString(
    _playbackKey,
    jsonEncode({
      'queue': [for (final episode in queue) episode.toJson()],
      'index': index,
      'positionMs': positionMs,
      'durationMs': durationMs,
    }),
  );
}
