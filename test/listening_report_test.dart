import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/episode_links.dart';
import 'package:nio_radio/library.dart';
import 'package:nio_radio/listening_report.dart';
import 'package:nio_radio/listening_stats.dart';
import 'package:shared_preferences/shared_preferences.dart';

Episode item(
  int id, {
  String album = '专辑',
  String host = '主持人',
  int published = 0,
}) => Episode(
  id: id,
  albumId: 1,
  title: '节目$id',
  albumName: album,
  host: host,
  albumPic: '',
  durationMs: 60000,
  onlineTime: published,
  audioUrl: 'https://example.com/$id',
);

void main() {
  late SharedPreferences prefs;
  late EpisodeLibrary library;
  final now = DateTime.utc(2026, 1, 2, 1).millisecondsSinceEpoch;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    library = EpisodeLibrary()..restore(prefs);
  });
  tearDown(() => library.dispose());

  test('weekly listening spans New Year, annual ranking counts repeated episodes and excludes placeholder hosts', () {
    library.record(
      item(1, album: '去年'),
      DateTime.utc(2025, 12, 28, 12).millisecondsSinceEpoch,
      90000,
    );
    library.record(
      item(2, album: '跨年', host: 'NIO Radio'),
      DateTime.utc(2025, 12, 31, 16, 0, 10).millisecondsSinceEpoch,
      70000,
    );
    library.record(item(2, album: '跨年', host: 'NIO Radio'), now, 20000);
    library.record(item(3, host: '小王'), now, 12000);
    library.record(item(4, host: '专辑'), now, 18000);
    final report = ListeningReport.read(prefs, now);
    expect(report.years, [2026, 2025]);
    expect(report.total, 60000);
    expect(report.week, 120000);
    expect(report.weeklyAlbum, '跨年');
    expect(report.host, '小王');
    expect(report.period, '早晨');
    expect(report.longest, '节目2 · 30 秒');
    final last = ListeningReport.read(prefs, now, year: 2025);
    expect(last.total, 150000);
    expect(last.week, report.week);
    expect(last.albums.first.key, '去年');
  });

  test(
    'damaged, future and malformed records do not affect the top five',
    () async {
      await prefs.setString('listening.2026-01-01', '{');
      for (final date in ['2026-01-03', '2026-02-30', '2025-12-32', 'bad']) {
        await prefs.setString(
          'listening.$date',
          '{"episodes":{"1":{"title":"无效","ms":10000}}}',
        );
      }
      for (var id = 1; id <= 7; id++) {
        library.record(item(id, album: '专辑$id'), now, id * 1000);
      }
      final report = ListeningReport.read(prefs, now);
      expect(report.total, 28000);
      expect(report.week, 28000);
      expect(report.years, [2026]);
      expect(report.albums.map((a) => a.key), [
        '专辑7',
        '专辑6',
        '专辑5',
        '专辑4',
        '专辑3',
      ]);
    },
  );

  test(
    'anniversary matches the Beijing calendar day only in earlier years',
    () {
      final date = DateTime.utc(2026, 1, 1);
      final stamp = DateTime.utc(2024, 12, 31, 16).millisecondsSinceEpoch;
      expect(publishedOnThisDay(item(1, published: stamp), date), true);
      expect(publishedOnThisDay(item(2, published: stamp - 1), date), false);
      expect(
        publishedOnThisDay(
          item(3, published: date.millisecondsSinceEpoch),
          date,
        ),
        false,
      );
      expect(publishedOnThisDay(item(4), date), false);
      expect(
        publishedOnThisDay(
          item(5, published: stamp).copyWith(playbackMode: 'live'),
          date,
        ),
        false,
      );
    },
  );

  testWidgets(
    'report starts empty, updates with actual listening and exports a 1080 by 1380 PNG',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListeningReportSheet(prefs: prefs, library: library),
          ),
        ),
      );
      expect(find.text('这一年还没有收听记录'), findsOneWidget);
      expect(find.text('保存图片'), findsNothing);
      final clock = DateTime.now().millisecondsSinceEpoch;
      library.record(item(2), clock, 30000);
      await tester.pump();
      expect(find.text('保存图片'), findsOneWidget);
      expect(find.text('分享年报'), findsOneWidget);
      final bytes = await tester.runAsync(
        () => annualReportImage(ListeningReport.read(prefs, clock)),
      );
      expect(bytes!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final header = ByteData.sublistView(bytes);
      expect(header.getUint32(16), 1080);
      expect(header.getUint32(20), 1380);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
