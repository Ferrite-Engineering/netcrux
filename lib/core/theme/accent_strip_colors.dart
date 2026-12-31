// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';

/// The width of the outline that marks an accent strip under high contrast,
/// the same 2 px the shared dock, tab chip and command palette cues draw.
const double kAccentStripOutlineWidth = 2;

/// How a strip, banner or pill tinted with an accent container draws: its
/// fill, the colour of its own text and glyphs, and an outline.
///
/// In the standard scheme the strip is the container and its text the
/// matched on-container colour, as before. Under high contrast
/// (`MediaQuery.highContrastOf`) the theme's maximum-contrast scheme turns the
/// four accent containers the other way, light on dark and dark on light.
/// The matched pair still reads, but the controls such a strip carries do
/// not: a tertiary button's label is the primary colour, a switch, a
/// segmented control and an icon button are drawn for the surface, and on a
/// light container in a dark theme each of them falls to about 2:1. So under
/// high contrast the strip is drawn on the surface, its text in `onSurface`,
/// and a [kAccentStripOutlineWidth] outline in the accent colour marks it in
/// place of the tint. Every control then sits on the surface it was drawn
/// for, and the strip's text gains contrast on the standard scheme's matched
/// pair.
@immutable
class AccentStripColors {
  const AccentStripColors._({
    required this.fill,
    required this.foreground,
    required this.edge,
  });

  /// The colours for a strip on [container], whose text is [onContainer],
  /// marked by [accent] under high contrast.
  factory AccentStripColors.of(
    BuildContext context, {
    required Color container,
    required Color onContainer,
    required Color accent,
  }) {
    if (!MediaQuery.highContrastOf(context)) {
      return AccentStripColors._(
        fill: container,
        foreground: onContainer,
        edge: null,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return AccentStripColors._(
      fill: scheme.surface,
      foreground: scheme.onSurface,
      edge: accent,
    );
  }

  /// A strip on the secondary container.
  factory AccentStripColors.secondary(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AccentStripColors.of(
      context,
      container: scheme.secondaryContainer,
      onContainer: scheme.onSecondaryContainer,
      accent: scheme.secondary,
    );
  }

  /// A strip on the tertiary container.
  factory AccentStripColors.tertiary(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AccentStripColors.of(
      context,
      container: scheme.tertiaryContainer,
      onContainer: scheme.onTertiaryContainer,
      accent: scheme.tertiary,
    );
  }

  /// A strip on the error container.
  factory AccentStripColors.error(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AccentStripColors.of(
      context,
      container: scheme.errorContainer,
      onContainer: scheme.onErrorContainer,
      accent: scheme.error,
    );
  }

  /// The strip's background.
  final Color fill;

  /// The colour of the strip's own text and glyphs.
  final Color foreground;

  /// The colour of the outline drawn round the strip under high contrast;
  /// null otherwise.
  final Color? edge;

  /// Whether the strip is drawn outlined (high contrast).
  bool get outlined => edge != null;

  /// The outline as a box border, or null when there is none.
  BoxBorder? get border => edge == null
      ? null
      : Border.all(color: edge!, width: kAccentStripOutlineWidth);

  /// The outline as a [Material] shape with [radius], or null when there is
  /// none.
  ShapeBorder? shape({double radius = 0}) => edge == null
      ? null
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: edge!, width: kAccentStripOutlineWidth),
        );
}
