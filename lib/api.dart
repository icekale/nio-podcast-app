import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;


const catalogUrl = 'https://nio.k4le.top/data/albums.json';
const albumListUrl = 'https://gateway-front-external.nio.com/moat/100914/v2/audio/list';
const daytimeUrl = 'https://gateway-front-external.nio.com/moat/100914/v3/radio/list?pageSize=87';
const fetchTimeout = Duration(seconds: 8);
/// The initial daytime request runs beside the catalog and must not hold the
/// home screen hostage when the daytime service is slow.
const daytimeLoadTimeout = Duration(seconds: 2);
/// Matches nio-podcast-web/src/api.js DAYTIME_REFRESH_MS.
const daytimeRefreshInterval = Duration(seconds: 60);

class ApiException implements Exception {
  ApiException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

class Episode {
  const Episode({
    required this.id,
    required this.title,
    required this.albumId,
    required this.albumName,
    required this.albumPic,
    this.albumPicDark = '',
    required this.host,
    required this.durationMs,
    required this.onlineTime,
    required this.audioUrl,
    this.playbackMode = '',
    this.liveAddress = '',
    this.liveState = '',
    this.liveStartTime = 0,
    this.liveDuration = 0,
    this.isReplay = false,
  });

  final int id;
  final String title;
  final int albumId;
  final String albumName;
  final String albumPic;
  final String albumPicDark;
  final String host;
  final int durationMs;
  final int onlineTime;
  final String audioUrl;
  /// Web-compatible playback hint; `loop-one` means single-track loop, `live`
  /// marks a live broadcast.
  final String playbackMode;
  final String liveAddress;
  final String liveState;
  final int liveStartTime;
  final int liveDuration;
  final bool isReplay;

  bool get isUpcoming => playbackMode == 'upcoming';
  bool get isLive => playbackMode == 'live';

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'albumId': albumId,
    'albumName': albumName,
    'albumPic': albumPic,
    'albumPicDark': albumPicDark,
    'host': host,
    'durationMs': durationMs,
    'onlineTime': onlineTime,
    'audioUrl': audioUrl,
    if (playbackMode.isNotEmpty) 'playbackMode': playbackMode,
    if (liveAddress.isNotEmpty) 'liveAddress': liveAddress,
    if (liveState.isNotEmpty) 'liveState': liveState,
    if (liveStartTime != 0) 'liveStartTime': liveStartTime,
    if (liveDuration != 0) 'liveDuration': liveDuration,
    if (isReplay) 'isReplay': true,
  };

  Episode copyWith({
    int? id,
    String? title,
    String? albumPic,
    String? audioUrl,
    String? playbackMode,
    String? liveAddress,
    String? liveState,
    int? liveStartTime,
    int? liveDuration,
    bool? isReplay,
  }) {
    return Episode(
      id: id ?? this.id,
      title: title ?? this.title,
      albumId: albumId,
      albumName: albumName,
      albumPic: albumPic ?? this.albumPic,
      albumPicDark: albumPicDark,
      host: host,
      durationMs: durationMs,
      onlineTime: onlineTime,
      audioUrl: audioUrl ?? this.audioUrl,
      playbackMode: playbackMode ?? this.playbackMode,
      liveAddress: liveAddress ?? this.liveAddress,
      liveState: liveState ?? this.liveState,
      liveStartTime: liveStartTime ?? this.liveStartTime,
      liveDuration: liveDuration ?? this.liveDuration,
      isReplay: isReplay ?? this.isReplay,
    );
  }

  factory Episode.fromJson(Map<String, dynamic> json) {
    return Episode(
      id: _asInt(json['id']),
      title: (json['title'] as String?) ?? '',
      albumId: _asInt(json['albumId']),
      albumName: (json['albumName'] as String?) ?? '',
      albumPic: (json['albumPic'] as String?) ?? '',
      albumPicDark: (json['albumPicDark'] as String?) ?? '',
      host: (json['host'] as String?) ?? '',
      durationMs: _asInt(json['durationMs']),
      onlineTime: _asInt(json['onlineTime']),
      audioUrl: (json['audioUrl'] as String?) ?? '',
      playbackMode: (json['playbackMode'] as String?) ?? '',
      liveAddress: (json['liveAddress'] as String?) ?? '',
      liveState: (json['liveState'] as String?) ?? '',
      liveStartTime: _asInt(json['liveStartTime']),
      liveDuration: _asInt(json['liveDuration']),
      isReplay: json['isReplay'] == true,
    );
  }

  factory Episode.fromCatalog(Map<String, dynamic> json) {
    return Episode(
      id: _asInt(json['id']),
      title: (json['title'] as String?)?.trim().isNotEmpty == true ? json['title'] as String : '未命名节目',
      albumId: _asInt(json['albumId']),
      albumName: (json['albumName'] as String?) ?? '',
      albumPic: (json['albumPic'] as String?) ?? '',
      albumPicDark: (json['albumPicDark'] as String?) ?? '',
      host: (json['host'] as String?) ?? '',
      // Cached catalogs round-trip Episode.toJson, which uses `durationMs`.
      durationMs: _asInt(json['duration'] ?? json['durationMs']),
      onlineTime: _asInt(json['onlineTime']),
      audioUrl: normalizeAudioUrl(json['audioUrl'] as String? ?? ''),
      playbackMode: (json['playbackMode'] as String?) ?? '',
    );
  }

  factory Episode.fromApi(Map<String, dynamic> json) {
    final host = json['host'];
    final hostText = host is List
        ? host.join(', ')
        : host is String
            ? host
            : (json['singer'] as String? ?? '');
    final rawId = json['audioId'] ?? json['id'];
    return Episode(
      id: _episodeId(rawId),
      title: (json['audioName'] as String?)?.trim().isNotEmpty == true
          ? json['audioName'] as String
          : '未命名节目',
      albumId: _asInt(json['albumId']),
      albumName: (json['albumName'] as String?) ?? '',
      albumPic: (json['albumPic'] as String?) ?? (json['audioPic'] as String?) ?? '',
      albumPicDark: (json['albumPicDark'] as String?) ?? '',
      host: hostText,
      durationMs: _asInt(json['duration']),
      onlineTime: _asInt(json['onlineTime'] ?? json['updateTime']),
      audioUrl: normalizeAudioUrl(
        (json['aacPlayUrl192'] as String?) ??
            (json['aacPlayUrl128'] as String?) ??
            (json['mp3PlayUrl64'] as String?) ??
            (json['audioUrl'] as String?) ??
            '',
      ),
      playbackMode: (json['playbackMode'] as String?) ?? '',
      liveAddress: liveAddressText(json['liveAddress']),
      liveState: _stringValue(json['liveState']).trim().toLowerCase(),
      liveStartTime: _asInt(json['liveStartTime']),
      liveDuration: _asInt(json['liveDuration']),
      isReplay: _isReplayFlag(json['isReplay']),
    );
  }
}

class Album {
  const Album({
    required this.id,
    required this.name,
    required this.imageUrl,
    this.imageUrlDark = '',
    this.description = '',
    this.host = '',
    this.category,
    this.episodeCount = 0,
    this.directorySubtitle = '',
    required this.evergreen,
    this.latestEpisode,
  });

  final int id;
  final String name;
  final String imageUrl;
  final String imageUrlDark;
  final String description;
  final String host;
  final String? category;
  final int episodeCount;
  final String directorySubtitle;
  final bool evergreen;
  final Episode? latestEpisode;

  factory Album.fromJson(Map<String, dynamic> json) {
    final latest = json['latestEpisode'];
    return Album(
      id: _asInt(json['id']),
      name: (json['name'] as String?) ?? '',
      imageUrl: (json['imageUrl'] as String?) ?? '',
      imageUrlDark: (json['imageUrlDark'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      host: (json['host'] as String?) ?? '',
      category: json['category'] as String?,
      episodeCount: _asInt(json['episodeCount'] ?? json['count']),
      directorySubtitle: (json['directorySubtitle'] as String?) ?? '',
      evergreen: json['evergreen'] == true,
      latestEpisode: latest is Map<String, dynamic> ? Episode.fromCatalog(latest) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'imageUrl': imageUrl,
    'imageUrlDark': imageUrlDark,
    'description': description,
    'host': host,
    if (category != null) 'category': category,
    'episodeCount': episodeCount,
    'directorySubtitle': directorySubtitle,
    'evergreen': evergreen,
    if (latestEpisode != null) 'latestEpisode': latestEpisode!.toJson(),
  };
}

class EpisodePage {
  const EpisodePage({required this.episodes, required this.hasMore});
  final List<Episode> episodes;
  final bool hasMore;
}

class Catalog {
  const Catalog({required this.generatedAt, required this.albums});
  final int generatedAt;
  final List<Album> albums;

  factory Catalog.fromJson(Map<String, dynamic> json) {
    final raw = json['albums'];
    if (raw is! List) {
      throw ApiException('INVALID_RESPONSE', '目录格式无效');
    }
    final albums = raw
        .whereType<Map>()
        .map((item) => Album.fromJson(Map<String, dynamic>.from(item)))
        .where((album) => album.latestEpisode != null)
        .toList()
      ..sort((a, b) {
        final time = (b.latestEpisode?.onlineTime ?? 0) - (a.latestEpisode?.onlineTime ?? 0);
        if (time != 0) return time;
        return a.id - b.id;
      });
    return Catalog(generatedAt: _asInt(json['generatedAt']), albums: albums);
  }

  Map<String, dynamic> toJson() => {
    'generatedAt': generatedAt,
    'albums': [for (final album in albums) album.toJson()],
  };
}

class HomeSelection {
  const HomeSelection({required this.heading, required this.episodes, List<Episode>? recordings, this.estimatedSeconds})
      : recordings = recordings ?? episodes;
  final String heading;
  final int? estimatedSeconds;

  /// Display order: pinned live items first, then [recordings].
  final List<Episode> episodes;

  /// Playback queue (live items excluded).
  final List<Episode> recordings;
}

typedef DaytimeEpisodes = ({List<Episode> episodes, List<Episode> liveEpisodes, List<Episode> upcoming});

String normalizeAudioUrl(String url) {
  if (url.isEmpty) return '';
  return url.startsWith('http://') ? 'https://${url.substring(7)}' : url;
}

String _stringValue(Object? value) => value == null ? '' : '$value';

/// Extracts the raw live address from the string or `{hlsUrl, url}` payload.
String liveAddressText(Object? address) {
  if (address is String) return address;
  if (address is Map) {
    final value = address['hlsUrl'] ?? address['url'];
    return value is String ? value : '';
  }
  return '';
}

/// Matches nio-podcast-web/src/api.js liveStreamUrl.
String liveStreamUrl(Object? address) {
  final url = liveAddressText(address).trim();
  if (url.isEmpty) return '';
  if (url.startsWith('//')) return 'https:$url';
  if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return '';
  return normalizeAudioUrl(url);
}

bool _isReplayFlag(Object? value) => value == true || value == 'true' || _asInt(value) == 1;

/// Stable negative id for live items without a numeric audioId, so the same
/// stream keeps its id across refreshes without colliding with recording ids.
int stableLiveId(String key) {
  var hash = 0;
  for (final unit in key.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return hash == 0 ? -1 : -hash;
}

int? _positiveInt(Object? value) {
  if (value is int) return value > 0 ? value : null;
  if (value is num) return value.isFinite && value > 0 ? value.toInt() : null;
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsed = num.tryParse(trimmed);
    if (parsed != null && parsed.isFinite && parsed > 0) return parsed.toInt();
  }
  return null;
}

String _idText(Object? value) {
  if (value is String) return value.trim();
  if (value is num || value is bool) return '$value';
  return '';
}

bool _invalidLiveId(Object? rawId) {
  if (rawId == null) return true;
  if (rawId is num) return !rawId.isFinite || rawId <= 0;
  if (rawId is String) {
    final text = rawId.trim();
    if (text.isEmpty) return true;
    final parsed = num.tryParse(text);
    return parsed != null && (!parsed.isFinite || parsed <= 0);
  }
  return true;
}

int _episodeId(Object? rawId) {
  final numeric = _positiveInt(rawId);
  if (numeric != null) return numeric;
  if (_invalidLiveId(rawId)) return 0;
  return stableLiveId(_idText(rawId));
}

bool _hasNoLiveInfo(Map<String, dynamic> item) {
  final address = item['liveAddress'];
  final hasAddress = address != null && address != '' && address != false;
  final hasState = item['liveState'] != null;
  final start = item['liveStartTime'];
  final hasStart = start != null && start != 0 && start != '' && start != false;
  return !hasAddress && !hasState && !hasStart;
}

const inactiveLiveStates = {'ended', 'finished', 'offline', 'replay', 'upcoming', 'scheduled', 'preview'};

/// Whether a cached live episode is still inside its broadcast window.
/// Used when hydrating the daytime cache so yesterday's stream is not shown.
bool isLiveEpisodeActive(Episode episode, {int? now}) {
  if (!episode.isLive) return false;
  if (inactiveLiveStates.contains(episode.liveState)) return false;
  final nowMs = now ?? DateTime.now().millisecondsSinceEpoch;
  final timestamp = episode.liveStartTime;
  final scale = timestamp > 0 && timestamp < 1000000000000 ? 1000 : 1;
  final start = timestamp * scale;
  final duration = episode.liveDuration * scale;
  if (start > nowMs) return false;
  if (start > 0 && duration > 0 && start + duration <= nowMs) return false;
  return true;
}

String _liveDedupeKey(Map<String, dynamic> item, Episode episode, int start) {
  final rawId = item['audioId'] ?? item['id'];
  if (!_invalidLiveId(rawId)) {
    final numeric = _positiveInt(rawId);
    return numeric != null ? '$numeric' : _idText(rawId);
  }
  return 'live-$start-${episode.title}';
}

/// Matches nio-podcast-web/src/api.js splitRadioList: separates active live
/// broadcasts from recordings and maps live items to `playbackMode: 'live'`
/// with a stable negative id when the source id is missing or non-numeric.
DaytimeEpisodes splitRadioList(List<Map<String, dynamic>> items, {int? now}) {
  final nowMs = now ?? DateTime.now().millisecondsSinceEpoch;
  final episodes = <Episode>[];
  final streams = <String, Episode>{};
  final upcoming = <String, Episode>{};
  for (final item in items) {
    final episode = Episode.fromApi(item);
    if (!episode.isReplay && _hasNoLiveInfo(item)) {
      episodes.add(episode);
      continue;
    }

    final state = episode.liveState;
    final timestamp = episode.liveStartTime;
    final scale = timestamp > 0 && timestamp < 1000000000000 ? 1000 : 1;
    final start = timestamp * scale;
    final duration = episode.liveDuration * scale;
    final key = _liveDedupeKey(item, episode, start);
    final art = item['audioPic'];
    final program = episode.copyWith(
      id: _positiveInt(key) ?? stableLiveId(key),
      albumPic: art is String && art.isNotEmpty ? art : episode.albumPic,
    );
    if (episode.isReplay || state == 'replay') {
      if (program.audioUrl.isNotEmpty) episodes.add(program.copyWith(isReplay: true, playbackMode: 'replay'));
      continue;
    }
    if (start > nowMs && start < 8640000000000000 && !{'ended', 'finished', 'offline'}.contains(state)) {
      upcoming[key] = program.copyWith(playbackMode: 'upcoming', audioUrl: '', liveStartTime: start, liveDuration: duration);
      continue;
    }
    final scheduled = start > 0 && duration > 0;
    final outsideWindow = start > nowMs || (scheduled && start + duration <= nowMs);
    final audioUrl = liveStreamUrl(item['liveAddress']);
    // Numeric status codes are not documented. Prefer the stream and its broadcast window.
    if (!inactiveLiveStates.contains(state) && !outsideWindow && (audioUrl.isNotEmpty || state == 'live' || scheduled)) {
      streams[key] = program.copyWith(
        audioUrl: audioUrl,
        playbackMode: 'live',
      );
    } else if (episode.audioUrl.isNotEmpty) {
      episodes.add(episode);
    }
  }
  upcoming.removeWhere((key, _) => streams.containsKey(key));
  final previews = upcoming.values.toList()..sort((a,b) => a.liveStartTime.compareTo(b.liveStartTime));
  return (episodes: episodes, liveEpisodes: streams.values.toList(), upcoming: previews);
}

/// Matches nio-podcast-web/src/catalog.js getBeijingDayKey (JS month is 0-based).
String beijingDayKey(int timestampMs) {
  final shifted = DateTime.fromMillisecondsSinceEpoch(timestampMs + 8 * 60 * 60 * 1000, isUtc: true);
  return '${shifted.year}-${shifted.month - 1}-${shifted.day}';
}

HomeSelection selectHomeEpisodes(List<Album> albums, {DateTime? now}) {
  final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final seen = <int>{};
  final latest = <Episode>[];
  for (final album in albums) {
    if (album.evergreen) continue;
    final episode = album.latestEpisode;
    if (episode == null || !seen.add(episode.id)) continue;
    latest.add(episode);
  }
  final today = latest.where((episode) => beijingDayKey(episode.onlineTime) == beijingDayKey(nowMs)).take(12).toList();
  if (today.isNotEmpty) {
    return HomeSelection(heading: '今日更新', episodes: today);
  }
  return HomeSelection(heading: '最新更新', episodes: latest.take(12).toList());
}

typedef CustomAlbumPageLoader = EpisodePage? Function(int albumId, {int page, int pageSize});
typedef CatalogAugmentor = Catalog Function(Catalog catalog);

class NioApi {
  NioApi({http.Client? client, this.customAlbumPageLoader, this.catalogAugmentor})
      : _client = client ?? http.Client();

  final http.Client _client;
  final CustomAlbumPageLoader? customAlbumPageLoader;
  final CatalogAugmentor? catalogAugmentor;

  Future<Catalog> fetchCatalog() {
    return _guardNetwork(() async {
      final response = await _get(catalogUrl);
      final decoded = jsonDecode(response);
      if (decoded is! Map) {
        throw ApiException('INVALID_RESPONSE', '目录格式无效');
      }
      final catalog = Catalog.fromJson(Map<String, dynamic>.from(decoded));
      return augmentCatalog(catalog);
    });
  }

  /// Applies the local catalog augmentor (e.g. the bundled 白噪音 album) to a
  /// catalog loaded from cache.
  Catalog augmentCatalog(Catalog catalog) => catalogAugmentor?.call(catalog) ?? catalog;

  Future<List<Episode>> fetchAlbumEpisodes(int albumId, {int page = 1, int pageSize = 30}) async {
    return (await fetchAlbumPage(albumId, page: page, pageSize: pageSize)).episodes;
  }

  Future<String> fetchShard(int id) => _guardNetwork(() async {
    final uri = Uri.parse(catalogUrl).resolve('episodes/$id.json');
    final response = await _client.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw ApiException('INDEX_ERROR', '节目索引加载失败');
    return utf8.decode(response.bodyBytes);
  });

  Future<EpisodePage> fetchAlbumPage(int albumId, {int page = 1, int pageSize = 30, bool ascending = false}) async {
    final custom = customAlbumPageLoader?.call(albumId, page: page, pageSize: pageSize);
    if (custom != null) return custom;
    return _guardNetwork(() async {
      final response = await _client
          .post(
            Uri.parse(albumListUrl),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'albumId': '$albumId',
              'sorttype': ascending ? '1' : '2',
              'pagenum': '$page',
              'pageSize': '$pageSize',
            },
          )
          .timeout(fetchTimeout);
      if (response.statusCode != 200) {
        throw ApiException('HTTP_ERROR', '音频服务返回 ${response.statusCode} 状态');
      }
      final payload = jsonDecode(response.body);
      final result = payload is Map ? payload['result'] : null;
      final dataList = result is Map ? result['dataList'] : null;
      if (dataList is! List) {
        throw ApiException('INVALID_RESPONSE', '音频服务返回了无法读取的数据');
      }
      final haveNext = result['haveNext'];
      return EpisodePage(
        episodes: dataList.whereType<Map>().map((item) => Episode.fromApi(Map<String, dynamic>.from(item))).toList(),
        hasMore: haveNext == 1 || haveNext == true,
      );
    });
  }

  Future<DaytimeEpisodes> fetchDaytimeEpisodes() {
    return _guardNetwork(() async {
      final response = await _get(daytimeUrl);
      final payload = jsonDecode(response);
      final result = payload is Map ? payload['result'] : null;
      if (result is! List) {
        throw ApiException('INVALID_RESPONSE', '日间服务返回了无法读取的数据');
      }
      final items = result.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
      final serverTime = payload is Map ? _asInt(payload['serverTime']) : 0;
      return splitRadioList(items, now: serverTime > 0 ? serverTime : DateTime.now().millisecondsSinceEpoch);
    });
  }

  Future<String> _get(String url) async {
    final response = await _client.get(Uri.parse(url)).timeout(fetchTimeout);
    if (response.statusCode != 200) {
      throw ApiException('HTTP_ERROR', '服务返回 ${response.statusCode} 状态');
    }
    return response.body;
  }
}

/// Maps transport and payload failures to readable Chinese [ApiException]s so
/// the UI never renders raw `SocketException`/`TimeoutException` text.
Future<T> _guardNetwork<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on ApiException {
    rethrow;
  } on TimeoutException {
    throw ApiException('NETWORK', '请求超时，请检查网络后重试');
  } on SocketException {
    throw ApiException('NETWORK', '无法连接服务器，请检查网络后重试');
  } on http.ClientException {
    throw ApiException('NETWORK', '无法连接服务器，请检查网络后重试');
  } on FormatException {
    throw ApiException('NETWORK', '服务返回的数据格式有误，请稍后重试');
  }
}

int _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('$value') ?? 0;
}
