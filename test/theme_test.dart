import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:nio_radio/widgets.dart';

Episode _episode({int id = 11, String title = '早间新闻'}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: 60000,
      onlineTime: 0,
      audioUrl: 'https://cdn.example/a.m4a',
    );

void main() {
  for (final brightness in Brightness.values) {
    final palette = NioPalette(brightness);
    final label = brightness.name;

    test('$label ColorScheme maps the NIO roles', () {
      final scheme = nioTheme(brightness).colorScheme;
      expect(scheme.onPrimary, NioColors.accentInk);
      expect(scheme.onSurfaceVariant, palette.mutedStrong);
      expect(scheme.outline, palette.line);
      expect(scheme.outlineVariant, palette.line);
      expect(scheme.surfaceContainerLowest, palette.surface);
      expect(scheme.surfaceContainerLow, palette.surface);
      expect(scheme.surfaceContainer, palette.surface);
      expect(scheme.surfaceContainerHigh, palette.surfaceSoft);
      expect(scheme.surfaceContainerHighest, palette.surfaceSoft);
      expect(scheme.inverseSurface, palette.ink);
      expect(scheme.onInverseSurface, palette.surface);
      expect(scheme.scrim, NioColors.scrim);
    });

    test('$label textButtonTheme uses tealDark and a 44dp minimum height', () {
      final style = nioTheme(brightness).textButtonTheme.style!;
      expect(style.foregroundColor!.resolve({}), palette.tealDark);
      expect(style.foregroundColor!.resolve({WidgetState.disabled}), palette.ink.withValues(alpha: 0.38));
      expect(style.minimumSize!.resolve({}), const Size(0, 44));
      expect(style.padding!.resolve({}), const EdgeInsets.symmetric(horizontal: 10, vertical: 8));
      final textStyle = style.textStyle!.resolve({})!;
      expect(textStyle.fontSize, 13);
      expect(textStyle.fontWeight, FontWeight.w600);
    });

    test('$label iconButtonTheme uses ink foreground', () {
      final style = nioTheme(brightness).iconButtonTheme.style!;
      expect(style.foregroundColor!.resolve({}), palette.ink);
    });
  }

  testWidgets('light TextButton renders tealDark instead of primary teal', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(body: Center(child: TextButton(onPressed: () {}, child: const Text('刷新目录')))),
      ),
    );
    final rich = tester.widget<RichText>(find.descendant(of: find.byType(TextButton), matching: find.byType(RichText)));
    expect(rich.text.style?.color, NioColors.lightTealDark);
    expect(tester.getSize(find.byType(TextButton)).height, greaterThanOrEqualTo(44));
  });

  testWidgets('dark TextButton renders dark tealDark', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.dark),
        home: Scaffold(body: Center(child: TextButton(onPressed: () {}, child: const Text('刷新目录')))),
      ),
    );
    final rich = tester.widget<RichText>(find.descendant(of: find.byType(TextButton), matching: find.byType(RichText)));
    expect(rich.text.style?.color, NioColors.darkTealDark);
  });

  testWidgets('FavoriteButton selected color follows palette', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(body: Center(child: FavoriteButton(favorited: true, onPressed: () {}))),
      ),
    );
    expect(tester.widget<Icon>(find.byIcon(Icons.favorite)).color, NioColors.lightTealDark);

    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.dark),
        home: Scaffold(body: Center(child: FavoriteButton(favorited: true, onPressed: () {}))),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Icon>(find.byIcon(Icons.favorite)).color, NioColors.logoTeal);
  });

  testWidgets('unselected FavoriteButton uses muted', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(body: Center(child: FavoriteButton(favorited: false, onPressed: () {}))),
      ),
    );
    expect(tester.widget<Icon>(find.byIcon(Icons.favorite_border)).color, NioColors.lightMuted);
  });

  testWidgets('IconCircleButton icon renders ink via iconButtonTheme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(body: Center(child: IconCircleButton(icon: Icons.menu, tooltip: '菜单', onPressed: () {}))),
      ),
    );
    final rich = tester.widget<RichText>(
      find.descendant(of: find.byType(IconCircleButton), matching: find.byType(RichText)),
    );
    expect(rich.text.style?.color, NioColors.lightInk);
  });

  testWidgets('home continue button keeps compact style and tealDark foreground', (tester) async {
    final episodes = [for (var i = 0; i < 10; i++) _episode(id: i + 1, title: '节目$i')];
    final player = RadioPlayer(skipAudio: true);
    player.restore(queue: [episodes.first], index: 0, history: const []);
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(
          body: HomeScreen(
            home: HomeSelection(heading: '今日更新', episodes: episodes),
            player: player,
            stale: false,
            refreshing: false,
            error: null,
            onRetry: () async {},
            onPlay: (_) {},
            onPlayAll: () {},
            onResume: () {},
            updatesCount: 0,
            onOpenFavorites: () {},
            onOpenAlbums: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.fling(find.byType(CustomScrollView), const Offset(0, -800), 2000);
    await tester.pumpAndSettle();

    // The home TopBar scrolls off-screen when _scrolled turns true, so inspect the offstage button.
    final button = find.widgetWithText(TextButton, '▶ 继续播放', skipOffstage: false);
    expect(button, findsOneWidget);
    final style = tester.widget<TextButton>(button).style!;
    expect(style.minimumSize!.resolve({}), const Size(0, 44));
    expect(style.padding!.resolve({}), const EdgeInsets.symmetric(horizontal: 9.6, vertical: 6.4));
    expect(style.textStyle!.resolve({})!.fontSize, 12.5);
    expect(style.textStyle!.resolve({})!.height, 1.2);
    final rich = tester.widget<RichText>(
      find.descendant(of: button, matching: find.byType(RichText, skipOffstage: false), skipOffstage: false),
    );
    expect(rich.text.style?.color, NioColors.lightTealDark);
  });

  testWidgets('home RefreshIndicator uses tealDark', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(
          body: HomeScreen(
            home: HomeSelection(heading: '今日更新', episodes: [_episode()]),
            player: RadioPlayer(skipAudio: true),
            stale: false,
            refreshing: false,
            error: null,
            onRetry: () async {},
            onPlay: (_) {},
            onPlayAll: () {},
            onResume: () {},
            updatesCount: 0,
            onOpenFavorites: () {},
            onOpenAlbums: () {},
          ),
        ),
      ),
    );
    expect(tester.widget<RefreshIndicator>(find.byType(RefreshIndicator)).color, NioColors.lightTealDark);
  });
}
