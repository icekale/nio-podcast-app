import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'custom_albums.dart';

typedef IndexResult = ({List<Episode> episodes, bool partial});
typedef _Shard = Map<int, List<Episode>>;

_Shard _decodeShard((String, List<Album>) request) {
  final data = jsonDecode(request.$1);
  if (data is! Map) throw const FormatException('无法读取节目索引');
  final result = <int, List<Episode>>{};
  for (final album in request.$2) {
    final rows = data['${album.id}'];
    if (rows is! List) continue;
    final episodes = <Episode>[];
    for (final row in rows) {
      if (row is! List ||
          row.length < 5 ||
          row[1] is! String ||
          row[4] is! String)
        continue;
      final episode = Episode.fromCatalog({
        'id': row[0],
        'title': row[1],
        'onlineTime': row[2],
        'duration': row[3],
        'audioUrl': row[4],
        'albumId': album.id,
        'albumName': album.name,
        'albumPic': album.imageUrl,
        'albumPicDark': album.imageUrlDark,
        'host': album.host,
      });
      if (episode.id > 0 && episode.audioUrl.isNotEmpty) episodes.add(episode);
    }
    result[album.id] = episodes;
  }
  return result;
}

class EpisodeIndex {
  EpisodeIndex(this.api, this.catalog);
  final NioApi api;
  final Catalog catalog;
  final _requests = <int, Future<_Shard>>{};

  Future<_Shard> _fetch(int id) async {
    try {
      final raw = await api.fetchShard(id);
      final albums = catalog.albums
          .where((album) => album.id % 16 == id)
          .toList();
      if (raw.length < 32768) return _decodeShard((raw, albums));
      return await compute(_decodeShard, (raw, albums));
    } catch (_) {
      _requests.remove(id);
      rethrow;
    }
  }

  Future<IndexResult> load(List<Album> albums, {Map<int, int>? since}) async {
    final ids = albums
        .where((a) => !isCustomAlbumId(a.id))
        .map((a) => a.id % 16)
        .toSet()
        .toList();
    final shards = <int, List<Episode>>{};
    var partial = false;
    // Bound in-flight downloads and JSON decoding on low-memory phones.
    Future<void> worker() async {
      while (ids.isNotEmpty) {
        final id = ids.removeLast();
        try {
          shards.addAll(await _requests.putIfAbsent(id, () => _fetch(id)));
        } catch (_) {
          partial = true;
        }
      }
    }

    await Future.wait(List.generate(3, (_) => worker()));
    final episodes = <int, Episode>{};
    for (final album in albums) {
      final items = isCustomAlbumId(album.id)
          ? customWhiteNoiseEpisodes
          : shards[album.id] ?? const <Episode>[];
      final cutoff = since?[album.id] ?? -1;
      for (final item in items) {
        if (item.onlineTime > cutoff) episodes[item.id] = item;
      }
      final latest = album.latestEpisode;
      if (latest != null &&
          latest.onlineTime > cutoff &&
          latest.audioUrl.isNotEmpty)
        episodes[latest.id] = latest;
    }
    final sorted = episodes.values.toList()
      ..sort((a, b) => b.onlineTime.compareTo(a.onlineTime));
    return (episodes: sorted, partial: partial);
  }
}
