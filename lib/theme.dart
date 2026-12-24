import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Copied from nio-podcast-web/src/App.css :root tokens.
class NioColors {
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightSurfaceSoft = Color(0xFFF5F8F9);
  static const lightAqua = Color(0xFFE7F7F7);
  static const lightTeal = Color(0xFF00B9B5);
  static const lightTealDark = Color(0xFF006F6D);
  static const lightInk = Color(0xFF08162E);
  static const lightMuted = Color(0xFF5F6B7B);
  static const lightMutedStrong = Color(0xFF4B586B);
  static const lightLine = Color(0xFFE8EDF0);

  static const darkSurface = Color(0xFF101A27);
  static const darkSurfaceSoft = Color(0xFF182433);
  static const darkAqua = Color(0xFF133239);
  static const darkTeal = Color(0xFF2BD0C6);
  static const darkTealDark = Color(0xFF8AF5EB);
  static const darkInk = Color(0xFFF0F6FA);
  static const darkMuted = Color(0xFFB8C4CE);
  static const darkMutedStrong = Color(0xFFD3DDE5);
  static const darkLine = Color(0xFF2B3949);

  static const logoTeal = Color(0xFF00BEBE);
  static const accentInk = Color(0xFF08162E);
  static const lightShadow = Color(0xFF091C2F);
  static const darkShadow = Color(0xFF000000);
  static const scrim = Color(0x61061220);
}

class NioPalette {
  const NioPalette(this.brightness);
  final Brightness brightness;
  bool get dark => brightness == Brightness.dark;
  Color get surface => dark ? NioColors.darkSurface : NioColors.lightSurface;
  Color get surfaceSoft => dark ? NioColors.darkSurfaceSoft : NioColors.lightSurfaceSoft;
  Color get aqua => dark ? NioColors.darkAqua : NioColors.lightAqua;
  Color get teal => dark ? NioColors.darkTeal : NioColors.lightTeal;
  Color get tealDark => dark ? NioColors.darkTealDark : NioColors.lightTealDark;
  Color get ink => dark ? NioColors.darkInk : NioColors.lightInk;
  Color get muted => dark ? NioColors.darkMuted : NioColors.lightMuted;
  Color get mutedStrong => dark ? NioColors.darkMutedStrong : NioColors.lightMutedStrong;
  Color get line => dark ? NioColors.darkLine : NioColors.lightLine;
  Color get danger => dark ? const Color(0xFFFF9292) : const Color(0xFFB53939);
  Color get shadow => dark ? NioColors.darkShadow : NioColors.lightShadow;
  Color get inversePrimary => dark ? NioColors.lightTealDark : NioColors.darkTeal;
}

/// Collapses custom animation durations when the platform "remove animations"
/// setting is enabled.
Duration nioMotion(BuildContext context, Duration base) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : base;

/// Page transition builder that renders routes instantly.
class NoAnimationPageTransitionsBuilder extends PageTransitionsBuilder {
  const NoAnimationPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

/// Page transition builder that renders the destination immediately when
/// animations are disabled, and otherwise keeps the existing Cupertino motion.
class NioPageTransitionsBuilder extends PageTransitionsBuilder {
  const NioPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const CupertinoPageTransitionsBuilder().transitionDuration;

  @override
  Duration get reverseTransitionDuration => const CupertinoPageTransitionsBuilder().reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition {
    final cupertino = const CupertinoPageTransitionsBuilder().delegatedTransition;
    if (cupertino == null) return null;
    return (context, animation, secondaryAnimation, allowSnapshotting, child) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return cupertino(context, animation, secondaryAnimation, allowSnapshotting, child);
    };
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return const CupertinoPageTransitionsBuilder().buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

/// Applies zero-duration page transitions when animations are disabled.
/// MaterialApp.builder wraps the Navigator, so routes pick up the zero
/// transition durations when they are pushed and popped.
Widget nioReducedMotionBuilder(BuildContext context, Widget? child) {
  if (child == null || !MediaQuery.disableAnimationsOf(context)) return child ?? const SizedBox.shrink();
  return Theme(
    data: Theme.of(context).copyWith(
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: NoAnimationPageTransitionsBuilder(),
          TargetPlatform.iOS: NoAnimationPageTransitionsBuilder(),
        },
      ),
    ),
    child: child,
  );
}

/// Thumb matching the web player: a surface-filled circle with a teal ring.
class NioSliderThumbShape extends SliderComponentShape {
  const NioSliderThumbShape({
    required this.enabledFill,
    required this.enabledStroke,
    required this.disabledFill,
    required this.disabledStroke,
    this.radius = 8,
    this.strokeWidth = 4.5,
  });

  final Color enabledFill;
  final Color enabledStroke;
  final Color disabledFill;
  final Color disabledStroke;
  final double radius;
  final double strokeWidth;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final fill = ColorTween(begin: disabledFill, end: enabledFill).evaluate(enableAnimation)!;
    final stroke = ColorTween(begin: disabledStroke, end: enabledStroke).evaluate(enableAnimation)!;
    canvas.drawCircle(center, radius, Paint()..color = fill);
    canvas.drawCircle(
      center,
      radius - strokeWidth / 2,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }
}

ThemeData nioTheme(Brightness brightness) {
  final palette = NioPalette(brightness);
  final overlay = SystemUiOverlayStyle(
    statusBarColor: palette.aqua,
    statusBarIconBrightness: palette.dark ? Brightness.light : Brightness.dark,
    systemNavigationBarColor: palette.surface,
    systemNavigationBarIconBrightness: palette.dark ? Brightness.light : Brightness.dark,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: palette.surface,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: palette.teal,
      onPrimary: NioColors.accentInk,
      primaryContainer: palette.aqua,
      onPrimaryContainer: palette.ink,
      secondary: palette.aqua,
      onSecondary: palette.ink,
      secondaryContainer: palette.aqua,
      onSecondaryContainer: palette.ink,
      tertiary: palette.tealDark,
      onTertiary: palette.surface,
      tertiaryContainer: palette.aqua,
      onTertiaryContainer: palette.ink,
      error: palette.danger,
      onError: palette.surface,
      errorContainer: palette.danger.withValues(alpha: 0.12),
      onErrorContainer: palette.danger,
      surface: palette.surface,
      onSurface: palette.ink,
      surfaceDim: palette.dark ? palette.surface : palette.surfaceSoft,
      surfaceBright: palette.dark ? palette.surfaceSoft : palette.surface,
      surfaceContainerLowest: palette.surface,
      surfaceContainerLow: palette.surface,
      surfaceContainer: palette.surface,
      surfaceContainerHigh: palette.surfaceSoft,
      surfaceContainerHighest: palette.surfaceSoft,
      onSurfaceVariant: palette.mutedStrong,
      outline: palette.line,
      outlineVariant: palette.line,
      shadow: palette.shadow,
      scrim: NioColors.scrim,
      inverseSurface: palette.ink,
      onInverseSurface: palette.surface,
      inversePrimary: palette.inversePrimary,
      surfaceTint: palette.surface,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: palette.tealDark,
        disabledForegroundColor: palette.ink.withValues(alpha: 0.38),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: palette.ink,
        disabledForegroundColor: palette.ink.withValues(alpha: 0.38),
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: NioPageTransitionsBuilder(),
        TargetPlatform.iOS: NioPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.aqua,
      foregroundColor: palette.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: overlay,
    ),
    textTheme: TextTheme(
      bodyMedium: TextStyle(color: palette.ink, height: 1.45),
      bodySmall: TextStyle(color: palette.muted),
    ),
  );
}
