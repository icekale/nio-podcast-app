import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'listening_stats.dart';
import 'platform_actions.dart';
import 'theme.dart';

Future<Uint8List> annualReportImage(ListeningReport report) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const ink = NioColors.lightInk;
  const accent = NioColors.lightTealDark;
  const muted = NioColors.lightMutedStrong;
  void write(
    String text,
    double y,
    double size,
    Color color, {
    double width = 920,
    bool right = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: width);
    painter.paint(canvas, Offset(right ? 1000 - painter.width : 80, y));
    painter.dispose();
  }

  canvas.drawColor(NioColors.lightSurface, BlendMode.src);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 1080, 320),
    Paint()..color = NioColors.lightAqua,
  );
  write('NIO Radio   /   ${report.year} 年度收听报告', 72, 42, accent);
  write(listeningDuration(report.total), 158, 76, ink);
  if (report.albums.isNotEmpty) write('最常听的专辑', 380, 36, muted);
  for (final (index, album) in report.albums.indexed) {
    final y = 462.0 + index * 78;
    write(album.key, y, 40, ink, width: 548);
    write(
      listeningDuration(album.value),
      y + 5,
      32,
      accent,
      width: 350,
      right: true,
    );
  }
  for (final (index, detail) in report.details.indexed) {
    final y = 880.0 + index * 142;
    write(detail.$1, y, 32, muted);
    write(detail.$2, y + 52, 40, ink);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(1080, 1380).whenComplete(picture.dispose);
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw StateError('无法生成图片');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}

class ListeningReportSheet extends StatefulWidget {
  const ListeningReportSheet({
    super.key,
    required this.prefs,
    required this.library,
  });
  final SharedPreferences prefs;
  final EpisodeLibrary library;

  @override
  State<ListeningReportSheet> createState() => _ListeningReportSheetState();
}

class _ListeningReportSheetState extends State<ListeningReportSheet> {
  late ListeningReport _report;
  int? _selectedYear;
  bool _exporting = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    widget.library.flush();
    _read();
    widget.library.listeningRevision.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.library.listeningRevision.removeListener(_refresh);
    super.dispose();
  }

  void _read() {
    _report = ListeningReport.read(
      widget.prefs,
      DateTime.now().millisecondsSinceEpoch,
      year: _selectedYear,
    );
  }

  void _refresh() => setState(_read);

  Future<void> _export({required bool share}) async {
    setState(() {
      _message = null;
      _exporting = true;
    });
    String? message;
    try {
      widget.library.flush();
      final report = _report;
      final bytes = await annualReportImage(report);
      if (!mounted) return;
      final saved = await actions.invokeMethod<bool>(
        share ? 'shareReport' : 'saveReport',
        {'year': report.year, 'png': bytes},
      );
      if (!share && saved == true) message = '年度报告图片已保存';
    } catch (_) {
      message = share ? '无法分享图片，请重试' : '无法保存图片，请重试';
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _message = message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = NioPalette(Theme.of(context).brightness);
    final report = _report;
    final heading = TextStyle(
      fontSize: 20,
      color: palette.ink,
      fontWeight: FontWeight.w600,
    );
    final muted = TextStyle(color: palette.mutedStrong);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('收听统计', style: heading)),
                IconButton(
                  tooltip: '关闭',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.aqua,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('本周收听', style: TextStyle(color: palette.tealDark)),
                  const SizedBox(height: 4),
                  Text(
                    listeningDuration(report.week),
                    style: heading.copyWith(fontSize: 26),
                  ),
                  if (report.weeklyAlbum != null)
                    Text('最常听《${report.weeklyAlbum}》', style: muted),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<int>(
                  value: report.year,
                  onChanged: _exporting
                      ? null
                      : (year) {
                          _selectedYear = year;
                          _message = null;
                          _refresh();
                        },
                  items: [
                    for (final year in report.years)
                      DropdownMenuItem(value: year, child: Text('$year 年度报告')),
                  ],
                ),
                Text(
                  '累计 ${listeningDuration(report.total)}',
                  style: TextStyle(
                    color: palette.tealDark,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (report.total == 0)
              const Text('这一年还没有收听记录')
            else ...[
              if (report.albums.isNotEmpty) Text('最常听的专辑', style: muted),
              for (final album in report.albums)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    children: [
                      Text(album.key),
                      Text(listeningDuration(album.value), style: muted),
                    ],
                  ),
                ),
              for (final (label, value) in report.details) ...[
                const SizedBox(height: 12),
                Text(label, style: muted),
                Text(value, style: const TextStyle(fontSize: 16)),
              ],
              const SizedBox(height: 22),
              Wrap(
                spacing: 12,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.download),
                    label: const Text('保存图片'),
                    onPressed: _exporting ? null : () => _export(share: false),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('分享年报'),
                    onPressed: _exporting ? null : () => _export(share: true),
                  ),
                ],
              ),
              if (_message != null)
                Semantics(liveRegion: true, child: Text(_message!)),
            ],
            const SizedBox(height: 16),
            Text('按北京时间统计，仅保存在本机。', style: muted),
          ],
        ),
      ),
    );
  }
}
