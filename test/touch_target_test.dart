import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:nio_radio/widgets.dart';

Widget _host(Widget child, {double width = 360, double textScale = 1.0}) {
  return MaterialApp(
    theme: nioTheme(Brightness.light),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: Center(child: SizedBox(width: width, child: child)),
    ),
  );
}

void _expectAtLeast44(WidgetTester tester, Finder finder) {
  final size = tester.getSize(finder);
  expect(size.width, greaterThanOrEqualTo(44), reason: 'width ${size.width}');
  expect(size.height, greaterThanOrEqualTo(44), reason: 'height ${size.height}');
}

const _scales = [1.0, 2.0];

void main() {
  for (final scale in _scales) {
    final at = '@${scale}x';

    testWidgets('FavoriteButton meets the 44dp target and keeps an 18dp icon $at', (tester) async {
      await tester.pumpWidget(
        _host(FavoriteButton(favorited: false, name: '资讯充电站', onPressed: () {}), textScale: scale),
      );
      _expectAtLeast44(tester, find.byType(FavoriteButton));
      _expectAtLeast44(tester, find.byTooltip('收藏 资讯充电站'));
      expect(tester.widget<Icon>(find.byIcon(Icons.favorite_border)).size, 18);
    });

    testWidgets('FavoriteButton in the 44dp album top-bar slot stays >=44dp $at', (tester) async {
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 44,
            child: Center(child: FavoriteButton(favorited: true, name: '资讯充电站', onPressed: () {})),
          ),
          textScale: scale,
        ),
      );
      _expectAtLeast44(tester, find.byTooltip('取消收藏 资讯充电站'));
    });

    testWidgets('grid AlbumRow favorite target is >=44dp $at', (tester) async {
      const album = Album(id: 5, name: '资讯充电站', imageUrl: '', evergreen: false);
      await tester.pumpWidget(
        _host(
          AlbumRow(album: album, grid: true, favorited: true, onOpen: () {}, onToggleFavorite: () {}),
          textScale: scale,
        ),
      );
      _expectAtLeast44(tester, find.byTooltip('取消收藏 资讯充电站'));
    });

    testWidgets('grid AlbumRow heart hit area reaches the bottom of its padded target $at', (tester) async {
      var toggled = 0;
      const album = Album(id: 5, name: '资讯充电站', imageUrl: '', evergreen: false);
      await tester.pumpWidget(
        _host(
          AlbumRow(album: album, grid: true, favorited: false, onOpen: () {}, onToggleFavorite: () => toggled++),
          textScale: scale,
        ),
      );
      final heart = find.byTooltip('收藏 资讯充电站');
      final rect = tester.getRect(heart);
      expect(rect.height, greaterThanOrEqualTo(44));
      await tester.tapAt(Offset(rect.center.dx, rect.bottom - 2));
      await tester.pump();
      expect(toggled, 1);
    });

    testWidgets('list AlbumRow favorite target is >=44dp $at', (tester) async {
      const album = Album(id: 5, name: '资讯充电站', imageUrl: '', evergreen: false);
      await tester.pumpWidget(
        _host(
          AlbumRow(album: album, favorited: false, onOpen: () {}, onToggleFavorite: () {}),
          textScale: scale,
        ),
      );
      _expectAtLeast44(tester, find.byTooltip('收藏 资讯充电站'));
    });

    testWidgets('IconCircleButton meets 44dp in and out of TopBar slots $at', (tester) async {
      await tester.pumpWidget(
        _host(IconCircleButton(icon: Icons.menu, tooltip: '菜单', onPressed: () {}), textScale: scale),
      );
      _expectAtLeast44(tester, find.byTooltip('菜单'));

      await tester.pumpWidget(
        _host(
          TopBar(
            leading: IconCircleButton(icon: Icons.arrow_back, tooltip: '返回', onPressed: () {}),
            title: const Text('全部专辑'),
            trailing: IconCircleButton(icon: Icons.search, tooltip: '搜索', onPressed: () {}),
          ),
          textScale: scale,
        ),
      );
      _expectAtLeast44(tester, find.byTooltip('返回'));
      _expectAtLeast44(tester, find.byTooltip('搜索'));
    });

    testWidgets('SearchField is at least 44dp tall $at', (tester) async {
      await tester.pumpWidget(
        _host(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SearchField(value: '', onChanged: (_) {}),
          ),
          textScale: scale,
        ),
      );
      _expectAtLeast44(tester, find.byType(TextField));
    });

    testWidgets('PrimaryPillButton and category headers stay >=44dp $at', (tester) async {
      await tester.pumpWidget(
        _host(PrimaryPillButton(label: '全部播放', icon: Icons.play_arrow, onPressed: () {}), textScale: scale),
      );
      _expectAtLeast44(tester, find.byType(FilledButton));

      await tester.pumpWidget(
        _host(
          CategoryAlbumSections(
            albums: const [Album(id: 5, name: '资讯充电站', imageUrl: '', category: 'news', evergreen: false)],
            favoriteIds: const [],
            onOpenAlbum: (_) {},
            onToggleFavorite: (_) {},
          ),
          textScale: scale,
        ),
      );
      final header = find.ancestor(of: find.text('资讯热点'), matching: find.byType(InkWell)).first;
      _expectAtLeast44(tester, header);
    });
  }

  testWidgets('FavoriteButton exposes toggled semantics', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(FavoriteButton(favorited: true, name: '资讯充电站', onPressed: () {})),
    );
    expect(tester.getSemantics(find.byType(FavoriteButton)).flagsCollection.isToggled, Tristate.isTrue);

    await tester.pumpWidget(
      _host(FavoriteButton(favorited: false, name: '资讯充电站', onPressed: () {})),
    );
    expect(tester.getSemantics(find.byType(FavoriteButton)).flagsCollection.isToggled, Tristate.isFalse);
    handle.dispose();
  });
}
