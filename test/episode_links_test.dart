import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/episode_links.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/platform_actions.dart';
import 'package:nio_radio/player.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const url = 'https://nio.k4le.top/album/5?ep=13&t=3';
  test(
    'only links to catalog albums on the production origin are accepted',
    () {
      expect(parseLink(url), (album: 5, episode: 13, seconds: 3));
      expect(
        parseLink(url.replaceFirst('nio.k4le.top', 'nio.k4le.top.example')),
        isNull,
      );
      expect(parseLink(url.replaceFirst('https', 'http')), isNull);
      expect(parseLink(url.replaceFirst('t=3', 't=-9'))?.seconds, 0);
    },
  );
  testWidgets(
    'cold link resolves a historical item and requires play for its precise timestamp',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final player = RadioPlayer(skipAudio: true);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        actions,
        (MethodCall call) async => url,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(actions, null));
      final api = NioApi(
        client: MockClient((request) async {
          final path = request.url.path;
          final data = path.endsWith('albums.json')
              ? {
                  'albums': [
                    {
                      'id': 5,
                      'name': '车友',
                      'latestEpisode': {
                        'id': 14,
                        'albumId': 5,
                        'title': '新节目',
                        'audioUrl': 'https://example.com/b',
                      },
                    },
                  ],
                }
              : path.endsWith('/5.json')
              ? {
                  '5': [
                    [13, '历史单集', 50000, 60000, 'https://example.com/a'],
                  ],
                }
              : {
                  'result': request.method == 'POST' ? {'dataList': []} : [],
                };
          return http.Response.bytes(
            utf8.encode(jsonEncode(data)),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      await tester.pumpWidget(NioRadioApp(api: api, player: player));
      await tester.pumpAndSettle();
      expect(player.playing, false);
      await tester.tap(find.text('从 0:03 播放'));
      await tester.pumpAndSettle();
      expect(player.position.inSeconds, 3);
      expect(episodeUrl(player.current!, 3), url);
    },
  );
}
