// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The [CruxButton] whose label is [label].
///
/// A button with an icon draws its label inside a `Text.rich`, which
/// `find.text` does not match, so tests name the button by its label.
Finder cruxButton(String label) => find.byWidgetPredicate(
  (widget) => widget is CruxButton && widget.label == label,
  description: 'CruxButton "$label"',
);

/// The [CruxIconButton] whose tooltip (its accessible name) is [tooltip].
Finder cruxIconButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is CruxIconButton && widget.tooltip == tooltip,
  description: 'CruxIconButton "$tooltip"',
);

/// A `Text` showing [text], whether it is a plain `Text` or the `Text.rich`
/// an owned control draws its label in (a button with an icon, a chip), which
/// `find.text` does not match: the icon or check glyph is a placeholder in
/// the span.
Finder cruxText(String text) => find.byWidgetPredicate((widget) {
  if (widget is! Text) return false;
  if (widget.data != null) return widget.data == text;
  final span = widget.textSpan;
  return span != null && span.toPlainText(includePlaceholders: false) == text;
}, description: 'Text "$text" (plain or rich)');
