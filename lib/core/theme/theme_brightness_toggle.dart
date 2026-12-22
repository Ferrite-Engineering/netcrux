// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart' show Brightness;
import 'package:crux_theme/crux_theme.dart';

/// Flips the active color-theme preset between Crux Light and Crux Dark.
/// Wired to `NetcruxAction.toggleTheme` (Cmd/Ctrl+Shift+K).
///
/// Brightness is driven entirely by the active color-theme preset:
/// `MaterialApp.themeMode` in `app.dart` is derived from the preset's
/// brightness via `themeModeFromBrightness`. The stored `AppThemeMode`
/// (light / dark / system) is not consulted for theming, so the toggle
/// activates the built-in preset of the opposite brightness rather than
/// writing that flag. From a non-default preset (e.g. Solarized Dark) it
/// lands on the built-in preset of the opposite brightness (Crux Light).
/// Activation goes through the NetCrux color-theme notifier, which records
/// the choice in `AppSettings.core.activeThemeName`.
///
/// Same behaviour as the WaveCrux and LintCrux toggles.
void toggleThemeBrightness(
  CruxColorThemeNotifier notifier,
  CruxColorTheme current,
) {
  final target = current.brightness == Brightness.dark
      ? cruxLightPresetId
      : cruxDarkPresetId;
  final next = builtinPresets()[target];
  if (next == null) return;
  notifier.activate(next);
}
