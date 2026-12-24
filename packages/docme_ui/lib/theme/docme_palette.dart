import 'package:flutter/cupertino.dart';

/// Accent role, used consistently for urgency and category cues.
///
/// Resolve to a colour with [DocMeTokens.accent]; the readable shade differs
/// between light and dark.
enum DocMeAccent { primary, medication, emergency, info, neutral }

/// Every colour the app paints, for one brightness.
///
/// `test/contrast_test.dart` holds these to WCAG AA (4.5:1), so a palette tweak
/// that makes text unreadable fails the build.
@immutable
class DocMeTokens {
  const DocMeTokens._({
    required this.brightness,
    required this.canvas,
    required this.canvasGlow,
    required this.surface,
    required this.surfaceMuted,
    required this.ink,
    required this.inkMuted,
    required this.hairline,
    required this.action,
    required this.onAction,
    required this._primary,
    required this._medication,
    required this._emergency,
    required this._info,
    required this._neutral,
  });

  /// The palette for the brightness the app is actually rendering in.
  ///
  /// Goes through [CupertinoTheme] rather than reading the platform setting
  /// directly. Mixing the two is what once put white text on white cards: the
  /// theme was pinned to dark while the surfaces followed the device.
  static DocMeTokens of(BuildContext context) =>
      CupertinoTheme.brightnessOf(context) == Brightness.dark ? dark : light;

  static const light = DocMeTokens._(
    brightness: Brightness.light,
    canvas: Color(0xFFEFF2EE),
    canvasGlow: Color(0xFFCFEFD2),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFF1F4F0),
    ink: Color(0xFF10150F),
    inkMuted: Color(0xFF566058),
    hairline: Color(0x14101510),
    action: Color(0xFF10150F),
    onAction: Color(0xFFFFFFFF),
    primary: Color(0xFF17693B),
    medication: Color(0xFF994009),
    emergency: Color(0xFFB3223A),
    info: Color(0xFF2450C4),
    neutral: Color(0xFF6140BE),
  );

  static const dark = DocMeTokens._(
    brightness: Brightness.dark,
    canvas: Color(0xFF0B0E0C),
    canvasGlow: Color(0xFF17301F),
    surface: Color(0xFF171C19),
    surfaceMuted: Color(0xFF222925),
    ink: Color(0xFFF2F6F2),
    inkMuted: Color(0xFF9DA8A0),
    hairline: Color(0x17FFFFFF),
    action: Color(0xFFC8F24E),
    onAction: Color(0xFF10150F),
    primary: Color(0xFF8FE39B),
    medication: Color(0xFFFFB680),
    emergency: Color(0xFFFF949F),
    info: Color(0xFF9CBBFF),
    neutral: Color(0xFFC3B0FF),
  );

  final Brightness brightness;

  /// Page background, and the soft glow at its top edge.
  final Color canvas;
  final Color canvasGlow;

  /// Cards, and the quieter fill used inside them.
  final Color surface;
  final Color surfaceMuted;

  final Color ink;
  final Color inkMuted;
  final Color hairline;

  /// Primary buttons and selected chips.
  final Color action;
  final Color onAction;

  final Color _primary;
  final Color _medication;
  final Color _emergency;
  final Color _info;
  final Color _neutral;

  Color accent(DocMeAccent role) => switch (role) {
    DocMeAccent.primary => _primary,
    DocMeAccent.medication => _medication,
    DocMeAccent.emergency => _emergency,
    DocMeAccent.info => _info,
    DocMeAccent.neutral => _neutral,
  };

  /// Opaque tint of an accent, for the fill behind an accent icon or label.
  Color accentFill(DocMeAccent role) => Color.alphaBlend(
    accent(role).withValues(alpha: brightness == Brightness.dark ? 0.16 : 0.10),
    surface,
  );
}

/// The sunrise gradient behind the next-dose card.
///
/// The same in light and dark mode: it is the one loud surface in the app, so
/// it carries its own ink instead of using the theme's.
abstract final class DocMeSunrise {
  static const sky = Color(0xFFC3B6F5);
  static const haze = Color(0xFFFFC9AE);
  static const ember = Color(0xFFFF8A4C);
  static const sun = Color(0xFFFFC65C);

  static const colors = [sky, haze, ember, sun];

  static const ink = Color(0xFF1E1026);
  static const onInk = Color(0xFFFFFFFF);
}
