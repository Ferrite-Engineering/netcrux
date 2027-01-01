// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// The button, chip and icon-button finders are the shared library's:
// `package:crux_ide_layout/crux_ide_layout_testing.dart`.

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
