// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The categorical palette several traces on show at once are drawn in, one
/// colour per trace's `colorSlot`, as 32-bit ARGB values so the canvas
/// (`Color(argb)`) and the SVG export (`#RRGGBB`) read the same numbers.
///
/// The hues are Okabe and Ito's colour-universal-design set ("Color Universal
/// Design: how to make figures and presentations that are friendly to
/// colorblind people", 2008), which stays distinguishable under the common
/// colour-vision deficiencies. Two of its eight are left out on both themes:
/// black, which is the canvas, and orange (`#E69F00`), which reads as the
/// selection's amber (`NetcruxColors.selectionAccent`, `#FFB627`). Of the
/// rest, each theme drops the one that disappears on its surface: yellow
/// (`#F0E442`) on the light theme, the dark blue (`#0072B2`) on the dark.
/// Slot order is the same on both themes from the second slot on, so a trace
/// keeps its colour name (vermillion, green, purple) across a theme change.
///
/// The suite's shared theme package holds one colour per token and leaves
/// palette-shaped tokens to each product (crux_theme's README, "Deferred"),
/// so this one lives with the product. Traces beyond the palette's length cycle through it
/// ([traceArgb]).
library;

/// The trace palette on a dark canvas.
const List<int> kTracePaletteDark = <int>[
  0xFF56B4E9, // sky blue
  0xFFD55E00, // vermillion
  0xFF009E73, // bluish green
  0xFFCC79A7, // reddish purple
  0xFFF0E442, // yellow
];

/// The trace palette on a light canvas.
const List<int> kTracePaletteLight = <int>[
  0xFF0072B2, // blue
  0xFFD55E00, // vermillion
  0xFF009E73, // bluish green
  0xFFCC79A7, // reddish purple
  0xFF56B4E9, // sky blue
];

/// The palette for a dark or light canvas.
List<int> tracePalette({required bool dark}) =>
    dark ? kTracePaletteDark : kTracePaletteLight;

/// The ARGB colour of trace slot [slot]: the palette's colour at that index,
/// cycling once the slots outnumber the colours. A negative slot (never
/// assigned) reads as slot 0 rather than throwing.
int traceArgb(int slot, {required bool dark}) {
  final palette = tracePalette(dark: dark);
  final i = slot < 0 ? 0 : slot % palette.length;
  return palette[i];
}

/// [traceArgb] as a CSS colour, `#RRGGBB`, for the SVG export.
String traceCssColor(int slot, {required bool dark}) {
  final rgb = traceArgb(slot, dark: dark) & 0xFFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
