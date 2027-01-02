import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The palette behind the calm friendly-flat redesign.
///
/// A warm-neutral canvas with a gentle surface ladder carries the app; depth
/// comes from hairline borders and soft shadows, not colour. A single vivid
/// [accent] (a fresh leaf-green by default, nodding to the nutrition brand) is
/// the only loud colour and is user-overridable via the accent picker / Material
/// You. The macro trio (carbs yellow, fat red, protein blue) stays fixed so the
/// dashboard always reads the same, whatever accent is chosen.
class AppPalette {
  final Brightness brightness;
  final Color canvas; // scaffold background
  final Color surface; // cards / sheets
  final Color surfaceMuted; // secondary fills, track backgrounds
  final Color border; // hairline outline
  final Color shadow; // soft shadow colour
  final Color accent; // the one vivid colour (overridable)
  final Color onAccent;
  final Color carbsColor;
  final Color fatColor;
  final Color proteinColor;
  final Color textStrong;
  final Color textMuted;

  const AppPalette({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.surfaceMuted,
    required this.border,
    required this.shadow,
    required this.accent,
    required this.onAccent,
    required this.carbsColor,
    required this.fatColor,
    required this.proteinColor,
    required this.textStrong,
    required this.textMuted,
  });

  Color get carbs => carbsColor;
  Color get fat => fatColor;
  Color get protein => proteinColor;

  /// What comes in, energy and water, and what is burned. Not macros, so not
  /// in their colours.
  Color get supplied => brightness == Brightness.light
      ? const Color(0xFF07907F)
      : const Color(0xFF26DBC3);
  Color get burned => brightness == Brightness.light
      ? const Color(0xFFC76800)
      : const Color(0xFFFFA426);

  /// [color] for a figure written in it: yellow cannot be read on white, so
  /// it is a dark gold there.
  Color asText(Color color) =>
      color == carbsColor && brightness == Brightness.light
          ? const Color(0xFF8F6600)
          : color;

  /// The ring once the day is over its goal. The scheme's error colour is made
  /// for text: on dark it is brighter, and would be paler with the glow.
  Color get ringOver => brightness == Brightness.light
      ? const Color(0xFFB8362C)
      : const Color(0xFFCB3F35);

  static const light = AppPalette(
    brightness: Brightness.light,
    canvas: Color(0xFFF7F4EF),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFEFEAE1),
    border: Color(0xFFE7E1D6),
    shadow: Color(0x14403A2E),
    // Deepened from #1FA971 so white-on-accent and accent-as-text both clear
    // WCAG AA (~4.6:1) on the light surface — buttons, nav labels and the ring.
    accent: Color(0xFF0E7A4D),
    onAccent: Color(0xFFFFFFFF),
    carbsColor: Color(0xFFFFBF00),
    fatColor: Color(0xFFE02B26),
    proteinColor: Color(0xFF1C66F0),
    textStrong: Color(0xFF2B2A27),
    // Darkened from #8A857C (~3.5:1) to ~4.6:1 so secondary text passes AA.
    textMuted: Color(0xFF6E685E),
  );

  static const dark = AppPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF1B1A18),
    surface: Color(0xFF252320),
    surfaceMuted: Color(0xFF302D28),
    border: Color(0xFF38352F),
    shadow: Color(0x33000000),
    accent: Color(0xFF34D08A),
    onAccent: Color(0xFF06281A),
    carbsColor: Color(0xFFFFCB1F),
    fatColor: Color(0xFFFF4F45),
    proteinColor: Color(0xFF3D9BFF),
    textStrong: Color(0xFFECE8E1),
    textMuted: Color(0xFFA39E94),
  );

  /// Returns a copy with the accent swapped for [newAccent] (accent picker or a
  /// harmonized Material You primary). The neutral canvas, surfaces and macro
  /// colours are untouched, so only the one vivid role follows the user.
  /// The text colour on the accent comes from [readableOn].
  AppPalette withAccent(Color newAccent) {
    final onNew = readableOn(newAccent);
    return AppPalette(
      brightness: brightness,
      canvas: canvas,
      surface: surface,
      surfaceMuted: surfaceMuted,
      border: border,
      shadow: shadow,
      accent: newAccent,
      onAccent: onNew,
      carbsColor: carbsColor,
      fatColor: fatColor,
      proteinColor: proteinColor,
      textStrong: textStrong,
      textMuted: textMuted,
    );
  }

  /// The text or icon colour for content drawn on [background]: whichever of
  /// white or the warm dark ink gives the higher WCAG contrast ratio. When
  /// neither reaches AA (4.5:1), as on red, teal, blue and pink, pure black
  /// replaces the ink: white or black always reaches at least 4.58:1.
  static Color readableOn(Color background) {
    const darkInk = Color(0xFF20201C);
    const black = Color(0xFF000000);
    final white = _contrastRatio(Colors.white, background);
    final ink = _contrastRatio(darkInk, background);
    if (math.max(white, ink) >= 4.5) {
      return white >= ink ? Colors.white : darkInk;
    }
    return white >= _contrastRatio(black, background) ? Colors.white : black;
  }

  /// The bar a message shows on: dark on a light page, and on a dark one a
  /// little lighter than the cards, not white.
  Color get messageBar => brightness == Brightness.light
      ? textStrong
      : const Color(0xFF3A3733);

  /// The accent for a button on [messageBar]: as light or dark as it takes to
  /// be read there, in its own hue.
  Color get _accentOnMessage {
    final bar = messageBar;
    final lighter = bar.computeLuminance() < 0.5;
    final hsl = HSLColor.fromColor(accent);
    var lightness = hsl.lightness;
    var color = accent;
    while (_contrastRatio(color, bar) < 5 && lightness > 0 && lightness < 1) {
      lightness = (lightness + (lighter ? 0.02 : -0.02)).clamp(0.0, 1.0);
      color = hsl.withLightness(lightness).toColor();
    }
    return color;
  }

  /// WCAG 2.x contrast ratio between two opaque colours.
  static double _contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
  }

  ColorScheme get colorScheme => ColorScheme(
        brightness: brightness,
        primary: accent,
        onPrimary: onAccent,
        primaryContainer: accent,
        onPrimaryContainer: onAccent,
        secondary: supplied,
        onSecondary: onAccent,
        secondaryContainer: surfaceMuted,
        onSecondaryContainer: textStrong,
        tertiary: burned,
        onTertiary: onAccent,
        tertiaryContainer: surfaceMuted,
        onTertiaryContainer: textStrong,
        // Material's own red is a pale pink in the dark.
        error: brightness == Brightness.light ? const Color(0xFFC4453A) : const Color(0xFFFF5449),
        onError: brightness == Brightness.light ? Colors.white : Colors.black,
        errorContainer: brightness == Brightness.light ? const Color(0xFFC4453A) : ringOver,
        onErrorContainer: Colors.white,
        inverseSurface: messageBar,
        onInverseSurface: brightness == Brightness.light ? surface : textStrong,
        surface: surface,
        onSurface: textStrong,
        surfaceContainerLowest: canvas,
        surfaceContainerLow: canvas,
        surfaceContainer: surfaceMuted,
        surfaceContainerHigh: surfaceMuted,
        surfaceContainerHighest: surfaceMuted,
        onSurfaceVariant: textMuted,
        outline: border,
        outlineVariant: border,
        surfaceTint: Colors.transparent,
        shadow: shadow,
        // The button in a message. Left out it is [onAccent], which may be as
        // dark as the message itself.
        inversePrimary: _accentOnMessage,
      );
}
