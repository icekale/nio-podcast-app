import 'dart:convert';
import 'dart:ui' show FontFeature, SemanticsAction, SemanticsFlag;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nio_radio/api.dart';
import 'package:nio_radio/main.dart';
import 'package:nio_radio/player.dart';
import 'package:nio_radio/screens.dart';
import 'package:nio_radio/theme.dart';
import 'package:nio_radio/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Client _client(int nowMs) {
  return MockClient((request) async {
    if (request.url.toString() == daytimeUrl) {
      return http.Response(jsonEncode({'result': []}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (request.url.toString() == albumListUrl) {
      return http.Response(
        jsonEncode({'result': {'haveNext': 0, 'dataList': []}}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return http.Response(
      jsonEncode({
        'generatedAt': nowMs,
        'albums': [
          {
            'id': 5,
            'name': '资讯充电站',
            'imageUrl': '',
            'category': 'news',
            'latestEpisode': {
              'id': 11,
              'title': '早间新闻',
              'albumId': 5,
              'albumName': '资讯充电站',
              'albumPic': '',
              'host': '',
              'duration': 60000,
              'onlineTime': nowMs,
              'audioUrl': 'https://cdn.example/a.m4a',
            },
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

Episode _episode(int id, String title, {int durationMs = 60000}) => Episode(
      id: id,
      title: title,
      albumId: 5,
      albumName: '资讯充电站',
      albumPic: '',
      host: '',
      durationMs: durationMs,
      onlineTime: 0,
      audioUrl: 'https://cdn.example/a.m4a',
    );

RadioPlayer _playingPlayer() {
  final player = RadioPlayer(skipAudio: true);
  player.restore(queue: [_episode(11, '早间新闻')], index: 0, history: const []);
  return player;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('nioMotion', () {
    testWidgets('returns base duration when animations are enabled', (tester) async {
      Duration? resolved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(builder: (context) {
            resolved = nioMotion(context, const Duration(milliseconds: 220));
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(resolved, const Duration(milliseconds: 220));
    });

    testWidgets('collapses to zero when animations are disabled', (tester) async {
      Duration? resolved;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Builder(builder: (context) {
            resolved = nioMotion(context, const Duration(milliseconds: 220));
            return const SizedBox.shrink();
          }),
        ),
      );
      expect(resolved, Duration.zero);
    });
  });

  testWidgets('disableAnimations zeroes page slides, switcher and chevron rotation', (tester) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: _playingPlayer()));
    await tester.pumpAndSettle();

    expect(find.byType(MiniPlayerBar), findsOneWidget);
    final switcher = tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
    expect(switcher.duration, Duration.zero);
    for (final slide in tester.widgetList<SlideTransition>(find.byType(SlideTransition))) {
      expect(slide.position.value, Offset.zero);
    }

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pump();
    // A zero-duration page slide lands on the albums screen in a single frame.
    expect(find.text('资讯热点'), findsOneWidget);
    for (final slide in tester.widgetList<SlideTransition>(find.byType(SlideTransition))) {
      expect(slide.position.value, Offset.zero);
    }
    final rotations = tester.widgetList<AnimatedRotation>(find.byType(AnimatedRotation)).toList();
    expect(rotations, isNotEmpty);
    for (final rotation in rotations) {
      expect(rotation.duration, Duration.zero);
    }
  });

  testWidgets('app follows disableAnimations back to normal durations', (tester) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: _playingPlayer()));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration, Duration.zero);

    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration, const Duration(milliseconds: 220));

    await tester.tap(find.byTooltip('全部专辑'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    // Normal motion still slides the page in.
    final slides = tester.widgetList<SlideTransition>(find.byType(SlideTransition)).toList();
    expect(slides.any((slide) => slide.position.value != Offset.zero), isTrue);
    await tester.pumpAndSettle();
    final rotation = tester.widget<AnimatedRotation>(find.byType(AnimatedRotation).first);
    expect(rotation.duration, const Duration(milliseconds: 160));
  });

  testWidgets('theme page transitions render without motion when disabled', (tester) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('第二页'))));
    await tester.pump();
    expect(find.text('第二页'), findsOneWidget);
    expect(find.byType(CupertinoPageTransition), findsNothing);
    await navigator.maybePop();
    await tester.pump();
    expect(find.text('第二页'), findsNothing);
  });

  testWidgets('normal motion keeps Cupertino page transitions', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: RadioPlayer(skipAudio: true)));
    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('第二页'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CupertinoPageTransition), findsWidgets);
    await tester.pumpAndSettle();
  });

  testWidgets('NioPageTransitionsBuilder returns the child unchanged when disabled', (tester) async {
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: const Scaffold(body: Text('home')),
      ),
    );
    final context = tester.element(find.text('home'));
    final theme = Theme.of(context);
    expect(theme.pageTransitionsTheme.builders[TargetPlatform.android], isA<NioPageTransitionsBuilder>());
    final route = MaterialPageRoute<void>(builder: (_) => const SizedBox.shrink());
    const marker = Text('marker');
    final transitioned = const NioPageTransitionsBuilder().buildTransitions(
      route,
      context,
      kAlwaysCompleteAnimation,
      kAlwaysDismissedAnimation,
      marker,
    );
    expect(transitioned, same(marker));
    const builder = NoAnimationPageTransitionsBuilder();
    expect(builder.transitionDuration, Duration.zero);
    expect(builder.reverseTransitionDuration, Duration.zero);
    expect(builder.delegatedTransition, isNull);
  });

  testWidgets('Chinese MaterialLocalizations drive refresh and barrier labels', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: _playingPlayer()));
    await tester.pumpAndSettle();

    final refreshContext = tester.element(find.byType(RefreshIndicator));
    final localizations = MaterialLocalizations.of(refreshContext);
    expect(Localizations.localeOf(refreshContext), const Locale('zh', 'CN'));
    expect(localizations.refreshIndicatorSemanticLabel, '刷新');
    expect(localizations.modalBarrierDismissLabel, '关闭');
  });

  testWidgets('BootApp configures the same Chinese localization', (tester) async {
    await tester.pumpWidget(const BootApp());
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.locale, const Locale('zh', 'CN'));
    expect(app.supportedLocales, const [Locale('zh', 'CN')]);
    expect(app.localizationsDelegates, nioLocalizationsDelegates);
    await tester.pumpAndSettle();
  });

  testWidgets('queue sheet barrier uses the web scrim and a Chinese dismiss label', (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await tester.pumpWidget(NioRadioApp(api: NioApi(client: _client(nowMs)), player: _playingPlayer()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('打开播放列表'));
    await tester.pumpAndSettle();

    final barrier = tester.widget<AnimatedModalBarrier>(find.byType(AnimatedModalBarrier));
    expect(barrier.color.value, const Color(0x61061220));
    expect(barrier.semanticsLabel, '关闭播放列表');
  });

  testWidgets('MiniPlayerBar labels use tabular figures and fixed 40dp widths', (tester) async {
    final player = RadioPlayer(skipAudio: true);
    player.restore(
      queue: [_episode(11, '早间新闻', durationMs: 59000)],
      index: 0,
      history: const [],
      position: const Duration(seconds: 5),
      duration: const Duration(seconds: 59),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(
          body: MiniPlayerBar(player: player, onToggle: () {}, onSeek: (_) {}, onOpenQueue: () {}),
        ),
      ),
    );
    await tester.pump();

    final left = find.text('0:05');
    final right = find.text('0:59');
    expect(left, findsOneWidget);
    expect(right, findsOneWidget);
    for (final finder in [left, right]) {
      final rich = tester.widget<RichText>(find.descendant(of: finder, matching: find.byType(RichText)));
      expect(rich.text.style?.fontFeatures, contains(const FontFeature.tabularFigures()));
      expect(tester.getSize(finder).width, greaterThanOrEqualTo(40));
    }
    expect(tester.widget<Text>(left).textAlign, TextAlign.end);
    expect(tester.widget<Text>(right).textAlign, TextAlign.start);
    expect(tester.getTopLeft(left).dx, lessThan(tester.getTopLeft(right).dx));
  });

  for (final brightness in Brightness.values) {
    testWidgets('MiniPlayerBar ${brightness.name} slider uses the outlined teal thumb', (tester) async {
      final palette = NioPalette(brightness);
      final player = RadioPlayer(skipAudio: true);
      player.restore(
        queue: [_episode(11, '早间新闻', durationMs: 60000)],
        index: 0,
        history: const [],
        position: const Duration(seconds: 10),
        duration: const Duration(seconds: 60),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: nioTheme(brightness),
          home: Scaffold(
            body: MiniPlayerBar(
              player: player,
              onToggle: () {},
              onSeek: (value) => player.seek(value),
              onOpenQueue: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final theme = tester.widget<SliderTheme>(
        find.ancestor(of: find.byType(Slider), matching: find.byType(SliderTheme)).first,
      ).data;
      expect(theme.trackHeight, 4);
      expect(theme.overlayShape, isA<RoundSliderOverlayShape>());
      expect((theme.overlayShape! as RoundSliderOverlayShape).overlayRadius, 14);
      expect(theme.overlayColor, palette.teal.withValues(alpha: 0.30));
      expect(theme.activeTrackColor, palette.teal);
      expect(theme.inactiveTrackColor, palette.line);
      final thumb = theme.thumbShape! as NioSliderThumbShape;
      expect(thumb.radius, 8);
      expect(thumb.strokeWidth, 4.5);
      expect(thumb.enabledFill, palette.surface);
      expect(thumb.enabledStroke, palette.teal);
      expect(thumb.disabledFill, palette.line);
      expect(thumb.disabledStroke, palette.muted);
      expect(thumb.getPreferredSize(true, false), const Size(16, 16));

      await tester.drag(find.byType(Slider), const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(player.position.inSeconds, greaterThan(10));
    });
  }

  testWidgets('disabled slider paints the muted thumb and exposes slider semantics', (tester) async {
    final handle = tester.ensureSemantics();
    final player = RadioPlayer(skipAudio: true);
    player.restore(
      queue: [_episode(11, '早间新闻', durationMs: 0)],
      index: 0,
      history: const [],
      duration: Duration.zero,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: nioTheme(Brightness.light),
        home: Scaffold(
          body: MiniPlayerBar(player: player, onToggle: () {}, onSeek: (_) {}, onOpenQueue: () {}),
        ),
      ),
    );
    await tester.pump();

    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    expect(tester.takeException(), isNull);
    final sliderNodes = find.semantics.byFlag(SemanticsFlag.isSlider).evaluate().toList();
    expect(sliderNodes, hasLength(1));
    final data = sliderNodes.single.getSemanticsData();
    expect(data.flagsCollection.isSlider, isTrue);
    expect(data.value, '0%');
    expect(data.hasAction(SemanticsAction.increase), isFalse);
    handle.dispose();
  });

  testWidgets('list bottom padding drops the mini player reserve when hidden', (tester) async {
    expect(listBottomPadding(24), 192);
    expect(listBottomPadding(24, miniPlayerVisible: false), 56);
    expect(listBottomPadding(0, miniPlayerVisible: false), 32);
  });
}
