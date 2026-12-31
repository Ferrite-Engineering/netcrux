// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;
import 'dart:ui';

// The oracle is WCAG 2.1, not the code under test: relative luminance
// L = 0.2126 R + 0.7152 G + 0.0722 B with each sRGB channel C (0..1)
// linearised as C / 12.92 when C <= 0.03928, else ((C + 0.055) / 1.055)^2.4;
// contrast ratio (L1 + 0.05) / (L2 + 0.05), L1 the lighter. Text in a
// high-contrast theme needs 7:1 (success criterion 1.4.6), a glyph or a
// component boundary 3:1 (1.4.11).

/// WCAG 2.1 relative luminance of [c] (its alpha ignored).
double wcagLuminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG 2.1 contrast ratio of [fg] painted on [bg], from 1 to 21. A
/// translucent [bg] is first laid over [backdrop] and a translucent [fg] over
/// the result (source-over), as they are painted.
double wcagContrast(Color fg, Color bg, {Color? backdrop}) {
  final under = backdrop == null ? bg : Color.alphaBlend(bg, backdrop);
  final over = Color.alphaBlend(fg, under);
  final la = wcagLuminance(over);
  final lb = wcagLuminance(under);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
