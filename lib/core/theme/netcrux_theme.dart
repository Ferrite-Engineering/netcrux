// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:netcrux/core/theme/netcrux_colors.dart';

/// Builders for the NetCrux themes: seed, canvas colours, and the choice of
/// the Crux Desktop layer (desktop platforms) or Material 3 (iOS and Android)
/// from `cruxThemeForDevice`.
///
/// Both light and dark themes are derived from a single brand seed
/// ([NetcruxColors.brandSeed], a muted amber). Dark is the default —
/// engineers stare at schematics for hours, and dark chrome is the
/// engineering-tool convention.
///
/// Each brightness also has a high-contrast variant, wired into
/// [MaterialApp.highContrastTheme] / [MaterialApp.highContrastDarkTheme] so
/// that when the OS reports the "increase contrast" accessibility setting the
/// chrome hardens. Its colour scheme is `cruxHighContrastColorScheme`, the one
/// every product uses: Material 3's maximum-contrast scheme for the brand
/// seed with fully opaque, maximum-visibility borders.
abstract final class NetcruxTheme {
  /// Light Material 3 theme.
  static ThemeData light() => _build(Brightness.light);

  /// Dark Material 3 theme — the NetCrux default.
  static ThemeData dark() => _build(Brightness.dark);

  /// High-contrast light theme — used when the platform reports the
  /// high-contrast accessibility setting is active.
  static ThemeData highContrastLight() =>
      _build(Brightness.light, highContrast: true);

  /// High-contrast dark theme — used when the platform reports the
  /// high-contrast accessibility setting is active.
  static ThemeData highContrastDark() =>
      _build(Brightness.dark, highContrast: true);

  static ThemeData _build(Brightness brightness, {bool highContrast = false}) {
    final isDark = brightness == Brightness.dark;
    // High contrast is the suite's one high-contrast scheme for the brand
    // seed: Material 3's maximum-contrast scheme with fully opaque borders.
    final colorScheme = highContrast
        ? cruxHighContrastColorScheme(
            seedColor: NetcruxColors.brandSeed,
            brightness: brightness,
          )
        : ColorScheme.fromSeed(
            seedColor: NetcruxColors.brandSeed,
            brightness: brightness,
          );
    final canvas = isDark
        ? NetcruxColors.darkCanvasBackground
        : NetcruxColors.lightCanvasBackground;
    // Desktop (macOS, Windows, Linux, web) gets the Crux Desktop component
    // themes; iOS and Android keep the stock Material 3 theme.
    return cruxThemeForDevice(
      colorScheme: colorScheme,
      highContrast: highContrast,
      mobile: () => ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorScheme: colorScheme,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
    ).copyWith(scaffoldBackgroundColor: canvas);
  }
}
