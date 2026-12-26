import 'package:flutter/material.dart';

import 'api.dart';
import 'episode_index.dart';
import 'format.dart';
import 'library.dart';
import 'platform_actions.dart';
import 'widgets.dart';

typedef EpisodeLink = ({int album, int? episode, int seconds});

EpisodeLink? parseLink(String? raw) {
  final uri = Uri.tryParse(raw ?? '');
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'nio.k4le.top' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty)
    return null;
  final match = RegExp(r'^/album/([0-9]+)/?$').firstMatch(uri.path);
  final album = int.tryParse(match?[1] ?? '') ?? 0;
  if (album <= 0) return null;
  final episode = int.tryParse(uri.queryParameters['ep'] ?? '');
  final seconds = int.tryParse(uri.queryParameters['t'] ?? '') ?? 0;
  return (
    album: album,
    episode: episode != null && episode > 0 ? episode : null,
    seconds: seconds > 0 ? seconds : 0,
  );
}

String episodeUrl(Episode episode, int seconds) => Uri.https(
  'nio.k4le.top',
  '/album/${episode.albumId}',
  {'ep': '${episode.id}', if (seconds > 0) 't': '$seconds'},
).toString();

Future<void> shareEpisode(
  BuildContext context,
  Episode episode, [
  int seconds = 0,
]) => platformAction(context, 'share', {
  'text':
      '${episode.title} · ${episode.albumName}\n${episodeUrl(episode, seconds)}',
}, '无法打开分享菜单');

class SharedEpisode extends StatefulWidget {
  const SharedEpisode({
    super.key,
    required this.index,
    required this.link,
    required this.album,
    required this.onPlay,
  });
  final EpisodeIndex index;
  final EpisodeLink link;
  final Album album;
  final void Function(Episode, Duration?) onPlay;
  @override
  State<SharedEpisode> createState() => _SharedEpisodeState();
}

class _SharedEpisodeState extends State<SharedEpisode> {
  late Future<IndexResult> _result = widget.index.load([widget.album]);
  @override
  Widget build(BuildContext context) => FutureBuilder<IndexResult>(
    future: _result,
    builder: (context, snapshot) {
      if (!snapshot.hasData) return const LinearProgressIndicator();
      final episode = snapshot.data!.episodes
          .where((e) => e.id == widget.link.episode)
          .firstOrNull;
      if (episode == null)
        return TextButton(
          onPressed: () =>
              setState(() => _result = widget.index.load([widget.album])),
          child: Text(snapshot.data!.partial ? '共享节目加载失败，重试' : '暂未找到分享的节目，重试'),
        );
      final t = widget.link.seconds;
      final expired =
          t > 86400 ||
          (episode.durationMs > 0 && t * 1000 >= episode.durationMs);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '分享的节目 · ${episode.title}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (expired) const Text('分享时间已超出节目时长'),
          TextButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: Text(t > 0 && !expired ? '从 ${formatClock(t)} 播放' : '从头播放'),
            onPressed: () =>
                widget.onPlay(episode, Duration(seconds: expired ? 0 : t)),
          ),
        ],
      );
    },
  );
}

bool publishedOnThisDay(Episode episode, DateTime today) {
  if (episode.onlineTime <= 0 ||
      episode.audioUrl.isEmpty ||
      episode.isLive ||
      episode.isUpcoming) {
    return false;
  }
  final published = beijingTime(episode.onlineTime);
  return published.year < today.year &&
      published.month == today.month &&
      published.day == today.day;
}

class EpisodeSearch extends StatefulWidget {
  const EpisodeSearch({
    super.key,
    required this.index,
    this.query = '',
    this.onThisDay,
    required this.onPlay,
  });
  final EpisodeIndex index;
  final String query;
  final DateTime? onThisDay;
  final void Function(Episode, List<Episode>) onPlay;
  @override
  State<EpisodeSearch> createState() => _EpisodeSearchState();
}

class _EpisodeSearchState extends State<EpisodeSearch> {
  late Future<IndexResult> _result = _load();
  Future<IndexResult> _load() => widget.index.load(widget.index.catalog.albums);
  List<Episode>? _source;
  List<Episode> _matches = [];
  String _query = '';
  int get _pageSize => widget.onThisDay == null ? 30 : 8;
  int _limit = 0;
  DateTime? _date;
  @override
  Widget build(BuildContext context) => FutureBuilder<IndexResult>(
    future: _result,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() => _result = _load()),
          child: const Text('历史节目加载失败，重试'),
        );
      }
      if (data == null) return const Text('正在加载节目索引…');
      final day = widget.onThisDay;
      if (_source != data.episodes || widget.query != _query || _date != day) {
        _limit = _pageSize;
        _date = day;
        _source = data.episodes;
        _query = widget.query;
        _matches = data.episodes
            .where(
              (e) => day != null
                  ? publishedOnThisDay(e, day)
                  : e.title.toLowerCase().contains(_query) ||
                        e.albumName.toLowerCase().contains(_query) ||
                        e.host.toLowerCase().contains(_query),
            )
            .toList();
      }
      final visible = _matches.take(_limit).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (data.partial)
            TextButton(
              onPressed: () => setState(() => _result = _load()),
              child: const Text('部分节目加载失败，重试'),
            ),
          SectionHeading(
            title: day == null ? '历史节目' : '那年今日',
            count: _matches.length,
          ),
          if (_matches.isEmpty && !data.partial)
            Text(day == null ? '没有找到匹配的节目' : '往年今天没有收录节目'),
          for (final episode in visible)
            EpisodeRow(
              episode: episode,
              dateLabel: day == null
                  ? null
                  : beijingTime(episode.onlineTime)
                        .toIso8601String()
                        .split('T')
                        .first,
              onPlay: () => widget.onPlay(episode, visible),
            ),
          if (_limit < _matches.length)
            TextButton(
              onPressed: () => setState(() => _limit += _pageSize),
              child: Text(day == null ? '加载更多节目' : '更多往年节目'),
            ),
        ],
      );
    },
  );
}
