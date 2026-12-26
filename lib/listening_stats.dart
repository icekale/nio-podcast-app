import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';

String listeningDuration(int ms) {
  final time = Duration(milliseconds: ms);
  if (time.inHours > 0) return '${time.inHours} 小时 ${time.inMinutes % 60} 分钟';
  if (time.inMinutes > 0) {
    return '${time.inMinutes} 分钟 ${time.inSeconds % 60} 秒';
  }
  return '${time.inSeconds} 秒';
}

class ListeningReport {
  ListeningReport._(this.year, this.years);
  final int year;
  final List<int> years;
  int week = 0;
  String? weeklyAlbum;
  int total = 0;
  List<MapEntry<String, int>> albums = [];
  String? host;
  String? period;
  String? longest;

  List<(String, String)> get details => [
    ('最常听的主播', host ?? '暂无主播署名'),
    ('常听时段', period ?? '暂无记录'),
    ('陪伴最久的节目', longest ?? '暂无记录'),
  ];

  factory ListeningReport.read(SharedPreferences prefs, int now, {int? year}) {
    final time = beijingTime(now);
    final today = DateTime.utc(time.year, time.month, time.day);
    final monday = today.subtract(
      Duration(days: today.weekday - DateTime.monday),
    );
    final years = {today.year};
    final days = <String, DateTime>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(listeningPrefix)) continue;
      final date = key.substring(listeningPrefix.length);
      if (date.length != 10) continue;
      final day = DateTime.tryParse('${date}T00:00:00Z');
      if (day == null ||
          day.isAfter(today) ||
          !day.toIso8601String().startsWith(date)) {
        continue;
      }
      years.add(day.year);
      days[key] = day;
    }
    final report = ListeningReport._(
      years.contains(year) ? year! : today.year,
      years.toList()..sort((a, b) => b.compareTo(a)),
    );
    final weekly = <String, int>{};
    final annual = <String, int>{};
    final hosts = <String, int>{};
    final episodes = <String, int>{};
    final titles = <String, String>{};
    final periods = <String, int>{};
    for (final day in days.entries) {
      final inWeek = !day.value.isBefore(monday);
      final inYear = day.value.year == report.year;
      if (!inYear && !inWeek) continue;
      final data = storedMap(prefs, day.key);
      final plays = data['episodes'];
      if (plays is! Map<String, dynamic>) continue;
      for (final entry in plays.entries) {
        final play = entry.value;
        if (play is! Map || play['title'] is! String) continue;
        final ms = play['ms'];
        if (ms is! int || ms <= 0 || ms > Duration.millisecondsPerDay) continue;
        final album = play['album'];
        if (inWeek) {
          report.week += ms;
          _add(weekly, album, ms);
        }
        if (!inYear) continue;
        report.total += ms;
        _add(annual, album, ms);
        final host = play['host'];
        if (host is String &&
            host.trim().toLowerCase() != 'nio radio' &&
            host.trim() != album) {
          _add(hosts, host, ms);
        }
        titles[entry.key] = play['title'];
        _add(episodes, entry.key, ms);
      }
      final slots = data['periods'];
      if (inYear && slots is Map) {
        for (final slot in slots.entries) {
          _add(periods, slot.key, slot.value);
        }
      }
    }
    report.weeklyAlbum = _rank(weekly).firstOrNull?.key;
    report.albums = _rank(annual).take(5).toList();
    report.host = _rank(hosts).firstOrNull?.key;
    report.period = _rank(periods).firstOrNull?.key;
    final longest = _rank(episodes).firstOrNull;
    if (longest != null) {
      report.longest =
          '${titles[longest.key]} · ${listeningDuration(longest.value)}';
    }
    return report;
  }
}

void _add(Map<String, int> totals, Object? name, Object? ms) {
  if (name is! String ||
      ms is! int ||
      ms <= 0 ||
      ms > Duration.millisecondsPerDay) {
    return;
  }
  final key = name.trim();
  if (key.isNotEmpty) totals[key] = (totals[key] ?? 0) + ms;
}

List<MapEntry<String, int>> _rank(Map<String, int> totals) =>
    totals.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
