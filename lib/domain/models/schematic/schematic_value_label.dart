// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';

/// A value drawn beside a wire of the schematic: what a net carries at a
/// waveform viewer's cursor (View > Show Values from WaveCrux).
///
/// Pure data in layout coordinates, so the canvas and the SVG export draw
/// the same labels in the same places.
@immutable
class SchematicValueLabel {
  /// Creates a label whose anchor is at ([x], [y]) on the wire.
  const SchematicValueLabel({
    required this.x,
    required this.y,
    required this.text,
  });

  /// The point on the wire the label belongs to, in layout coordinates. The
  /// label is drawn just above and to the right of it.
  final double x;

  /// See [x].
  final double y;

  /// The value as shown: a bit, or a bus value in the radix it came in.
  final String text;

  /// Gap between the anchor and the label's lower-left corner.
  static const double gap = 2;

  /// The longest a label is drawn before its end is elided.
  static const double maxWidth = 200;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SchematicValueLabel &&
          other.x == x &&
          other.y == y &&
          other.text == text);

  @override
  int get hashCode => Object.hash(x, y, text);

  @override
  String toString() => 'SchematicValueLabel($text @ $x,$y)';
}
