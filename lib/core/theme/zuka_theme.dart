import 'package:flutter/material.dart';

import 'zuka_colors.dart';
import 'zuka_typography.dart';

/// Assembles the Vol 25 tokens into a single dark [ThemeData]. ZUKA has one
/// canonical surface: Midnight ("the city at 2am"). There is no light theme —
/// the brand is dark-native (Vol 25 Ch 4).
///
/// Colour-as-information is enforced at the token layer, so this theme does NOT
/// route brand energy colours (coral/gold/forest) through the ColorScheme's
/// primary/secondary slots — those semantic status colours are applied
/// explicitly by the components that own a state (StatusPill, band accents),
/// never inherited ambiently where they could leak onto unrelated surfaces.
class ZukaTheme {
  ZukaTheme._();

  static ThemeData get dark {
    const scheme = ColorScheme.dark(
      surface: ZukaColors.ink0,
      onSurface: ZukaColors.ink5,
      // Primary action = Ember Gold (Vol 25: gold is the primary-action colour).
      primary: ZukaColors.emberGold,
      onPrimary: ZukaColors.midnight,
      error: ZukaColors.error,
      onError: ZukaColors.ink5,
      outline: ZukaColors.ink2,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: ZukaColors.midnight,
      colorScheme: scheme,
      fontFamily: 'Inter',
      textTheme: const TextTheme(
        displayLarge: ZukaTypography.display,
        headlineLarge: ZukaTypography.h1,
        headlineMedium: ZukaTypography.h2,
        titleMedium: ZukaTypography.h3,
        bodyLarge: ZukaTypography.body,
        bodyMedium: ZukaTypography.body,
        labelLarge: ZukaTypography.bodyStrong,
        bodySmall: ZukaTypography.caption,
        labelSmall: ZukaTypography.micro,
      ).apply(
        bodyColor: ZukaColors.ink5,
        displayColor: ZukaColors.ink5,
      ),
      dividerColor: ZukaColors.ink2,
    );
  }
}
