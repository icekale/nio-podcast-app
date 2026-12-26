import 'package:flutter/material.dart';

import 'api.dart';
import 'episode_index.dart';
import 'widgets.dart';

class SubscriptionUpdates extends StatefulWidget {
  const SubscriptionUpdates({
    super.key,
    required this.index,
    required this.albums,
    required this.since,
    required this.onRead,
    required this.onPlay,
  });
  final EpisodeIndex index;
  final List<Album> albums;
  final Map<int, int> since;
  final ValueChanged<List<Album>> onRead;
  final void Function(Episode, List<Episode>) onPlay;

  @override
  State<SubscriptionUpdates> createState() => _SubscriptionUpdatesState();
}

class _SubscriptionUpdatesState extends State<SubscriptionUpdates> {
  late Future<IndexResult> _result = _load();
  int _shown = 20;
  Future<IndexResult> _load() =>
      widget.index.load(widget.albums, since: widget.since);

  @override
  Widget build(BuildContext context) => FutureBuilder<IndexResult>(
    future: _result,
    builder: (context, snapshot) {
      final items =
          snapshot.data?.episodes ??
          [
            for (final album in widget.albums)
              if (album.latestEpisode != null) album.latestEpisode!,
          ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeading(title: '有更新', count: items.length),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              if (snapshot.data?.partial == true || snapshot.hasError)
                TextButton(
                  onPressed: () => setState(() => _result = _load()),
                  child: const Text('部分节目加载失败，重试'),
                ),
              TextButton(
                onPressed: () => widget.onRead(widget.albums),
                child: const Text('全部标为已读'),
              ),
            ],
          ),
          for (final item in items.take(_shown))
            EpisodeRow(
              episode: item,
              onPlay: () {
                widget.onPlay(item, items);
                widget.onRead(
                  widget.albums
                      .where((album) => album.id == item.albumId)
                      .toList(),
                );
              },
            ),
          if (items.length > _shown)
            TextButton(
              onPressed: () => setState(() => _shown += 20),
              child: const Text('查看更多更新'),
            ),
        ],
      );
    },
  );
}

class CityOptions extends StatelessWidget {
  const CityOptions({
    super.key,
    required this.albums,
    required this.cities,
    required this.toggle,
  });
  final List<Album> albums;
  final Set<int> cities;
  final ValueChanged<int> toggle;

  @override
  Widget build(BuildContext context) {
    final options = albums
        .where((a) => a.name.trim().endsWith('城市资讯'))
        .toList();
    if (options.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      title: Text(cities.isEmpty ? '城市偏好' : '城市偏好 · ${cities.length}'),
      tilePadding: EdgeInsets.zero,
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final album in options)
              FilterChip(
                label: Text(
                  album.name.trim().replaceFirst(RegExp(r'城市资讯$'), ''),
                ),
                selected: cities.contains(album.id),
                onSelected: (_) => toggle(album.id),
              ),
          ],
        ),
      ],
    );
  }
}
