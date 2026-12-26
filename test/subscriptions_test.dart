import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/catalog.dart';
import 'package:nio_radio/episode_index.dart';

void main() {
  const local = Episode(
    id: 9,
    title: '本地',
    albumId: 1,
    albumName: '上海城市资讯',
    albumPic: '',
    host: '',
    durationMs: 60000,
    onlineTime: 100000,
    audioUrl: 'https://example.com/a',
  );
  const city = Album(
    id: 1,
    name: '上海城市资讯',
    imageUrl: '',
    evergreen: false,
    latestEpisode: local,
  );
  const another = Album(id: 2, name: '其他', imageUrl: '', evergreen: false);
  const catalog = Catalog(generatedAt: 120000, albums: [city, another]);
  test('a preferred city appears once, only for today', () {
    expect(prioritizeCities([local], catalog.albums, {1}, 120000), [local]);
    expect(prioritizeCities([], catalog.albums, {1}, 120000), [local]);
    expect(prioritizeCities([], catalog.albums, {1}, 90120000), isEmpty);
  });
  test('subscription index retries a failed shard, reuses others and respects each read time', () async {
    final paths = <String>[];
    final api = NioApi(
      client: MockClient((request) async {
        final path = request.url.path;
        paths.add(path);
        if (path.endsWith('/2.json') &&
            paths.where((p) => p == path).length == 1)
          return http.Response('', 503);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              '1': [
                [8, '过去', 50000, 60000, 'https://example.com/b'],
              ],
              '2': [
                [10, '新节目', 90000, 60000, 'https://example.com/c'],
              ],
            }),
          ),
          200,
        );
      }),
    );
    final index = EpisodeIndex(api, catalog);
    expect((await index.load(catalog.albums)).partial, true);
    final result = await index.load(
      catalog.albums,
      since: {1: 50000, 2: 70000},
    );
    expect(result.partial, false);
    expect(result.episodes.map((e) => e.id), [9, 10]);
    expect(paths.length, 3);
    expect(selectUpdatedAlbums(catalog.albums, [1], 10, {1: 100000}), isEmpty);
  });
  test('album sort is sent to the service on every page', () async {
    final api = NioApi(
      client: MockClient((request) async {
        expect(request.bodyFields['sorttype'], '1');
        expect(request.bodyFields['pagenum'], '2');
        return http.Response('{"result":{"dataList":[]}}', 200);
      }),
    );
    expect(
      (await api.fetchAlbumPage(1, ascending: true, page: 2)).episodes,
      isEmpty,
    );
  });
}
