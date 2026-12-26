import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'custom_albums.dart';

const playbackRates = [0.8, 1.0, 1.25, 1.5, 2.0];
const listeningPrefix = 'listening.';
DateTime beijingTime(int ms) => DateTime.fromMillisecondsSinceEpoch(
  ms,
  isUtc: true,
).add(const Duration(hours: 8));

String listeningPeriod(int hour) => switch (hour) {
  < 6 || >= 22 => '深夜',
  < 9 => '早晨',
  < 12 => '上午',
  < 14 => '中午',
  < 17 => '下午',
  < 20 => '傍晚',
  _ => '晚上',
};

Map<String, dynamic> storedMap(SharedPreferences prefs, String key) {
  final raw = prefs.get(key);
  if (raw is String) {
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic>) return parsed;
    } on FormatException {
      /* Ignore damaged entries independently. */
    }
  }
  return {};
}

class EpisodeProgress {
  const EpisodeProgress(this.position, this.duration, {this.done = false});
  final Duration position;
  final Duration duration;
  final bool done;
  String get label => done ? '已听完' : '已听$percent%';
  int get percent => done
      ? 100
      : duration.inMilliseconds <= 0
      ? 0
      : (100 * position.inMilliseconds / duration.inMilliseconds).round().clamp(
          0,
          99,
        );
}

class EpisodeLibrary extends ChangeNotifier {
  SharedPreferences? _prefs;
  final saved = <Episode>[];
  final _progress = <int, EpisodeProgress>{};
  double speed = 1;
  int completionRevision = 0;
  EpisodeProgress? progress(int id) => _progress[id];
  bool contains(int id) => saved.any((e) => e.id == id);

  void restore(SharedPreferences prefs) {
    _prefs = prefs;
    final rate = prefs.get('speed');
    if (rate is double && playbackRates.contains(rate)) speed = rate;
    saved.clear();
    for (final row
        in prefs.getStringList('savedEpisodes') ?? const <String>[]) {
      try {
        final episode = Episode.fromJson(jsonDecode(row));
        if (!episode.isLive && !episode.isUpcoming) saved.add(episode);
      } catch (_) {
        /* Keep the other saved episodes. */
      }
    }
    _progress.clear();
    for (final key in prefs.getKeys().where((k) => k.startsWith('progress.'))) {
      final id = int.tryParse(key.substring('progress.'.length));
      final item = storedMap(prefs, key);
      final pos = item['position'];
      final length = item['duration'];
      if (id != null &&
          pos is int &&
          length is int &&
          pos >= 0 &&
          length >= 0) {
        _progress[id] = EpisodeProgress(
          Duration(milliseconds: pos),
          Duration(milliseconds: length),
          done: item['done'] == true,
        );
      }
    }
  }

  void toggle(Episode episode) {
    if (episode.isLive || episode.isUpcoming) return;
    if (contains(episode.id)) {
      saved.removeWhere((e) => e.id == episode.id);
    } else {
      saved.insert(0, episode);
    }
    unawaited(
      _prefs?.setStringList('savedEpisodes', [
        for (final e in saved) jsonEncode(e.toJson()),
      ]),
    );
    notifyListeners();
  }

  void setRate(double value) {
    speed = value;
    unawaited(_prefs?.setDouble('speed', value));
    notifyListeners();
  }

  void recordProgress(
    Episode? episode,
    Duration position,
    Duration duration, {
    bool done = false,
  }) {
    if (episode == null ||
        episode.isLive ||
        episode.isUpcoming ||
        isLoopingEpisode(episode))
      return;
    final length = duration > Duration.zero
        ? duration
        : Duration(milliseconds: episode.durationMs);
    if (!done && (position <= Duration.zero || length <= Duration.zero)) return;
    final old = progress(episode.id);
    if (old?.done == done &&
        old?.position == position &&
        old?.duration == length)
      return;
    if ((old?.done ?? false) != done) completionRevision++;
    _progress[episode.id] = EpisodeProgress(position, length, done: done);
    unawaited(
      _prefs?.setString(
        'progress.${episode.id}',
        jsonEncode({
          'position': position.inMilliseconds,
          'duration': length.inMilliseconds,
          'done': done,
        }),
      ),
    );
    notifyListeners();
  }

  // Measure elapsed playback time, independent of seeking, buffering and speed.
  Episode? _listening;
  final _clock = Stopwatch();
  Timer? _tick;
  void listenTo(Episode? episode) {
    if (episode?.id == _listening?.id && episode?.isLive == _listening?.isLive)
      return;
    flush();
    _tick?.cancel();
    _listening = episode;
    if (episode == null) {
      _clock.stop();
    } else {
      _clock.start();
      _tick = Timer.periodic(const Duration(seconds: 15), (_) => flush());
    }
  }

  void flush() {
    final elapsed = _clock.elapsedMilliseconds;
    _clock.reset();
    if (_listening != null && elapsed > 0)
      record(_listening!, DateTime.now().millisecondsSinceEpoch, elapsed);
  }

  final listeningRevision = ValueNotifier(0);

  void record(Episode episode, int end, int elapsed) {
    final prefs = _prefs;
    if (prefs == null) return;
    const hour = Duration.millisecondsPerHour;
    for (var cursor = end - elapsed; cursor < end;) {
      final time = beijingTime(cursor);
      final until = ((cursor ~/ hour + 1) * hour).clamp(cursor, end);
      final key = listeningPrefix + time.toIso8601String().split('T').first;
      final day = storedMap(prefs, key);
      final episodes = day['episodes'] is Map ? day['episodes'] as Map : {};
      final periods = day['periods'] is Map ? day['periods'] as Map : {};
      final slot = listeningPeriod(time.hour);
      final id = '${episode.id}';
      final old = episodes[id];
      int added(dynamic ms) => (ms is int && ms > 0 ? ms : 0) + until - cursor;
      episodes[id] = {
        'title': episode.title,
        'album': episode.albumName,
        'host': episode.host,
        'ms': added(old is Map ? old['ms'] : null),
      };
      periods[slot] = added(periods[slot]);
      unawaited(
        prefs.setString(
          key,
          jsonEncode({'episodes': episodes, 'periods': periods}),
        ),
      );
      cursor = until;
    }
    listeningRevision.value++;
  }

  @override
  void dispose() {
    listenTo(null);
    listeningRevision.dispose();
    super.dispose();
  }
}
