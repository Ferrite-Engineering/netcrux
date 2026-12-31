// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:netcrux/domain/models/schematic/boundary_port_label.dart';

/// The room a cone view's module frame takes around its contents: the
/// layout (`buildElkConeLayoutInput`) leaves it, and the canvas and the SVG
/// export draw the frame's title and pin names in it.
abstract final class ConeFrameMetrics {
  /// The margin between a frame's edge and what it holds, before the room
  /// for its title and its pin names.
  static const double padding = 12;

  /// The height left for the title, one line of the small label style.
  static const double titleHeight = 16;

  /// The widest a frame's title is drawn; a longer one is cut short with an
  /// ellipsis.
  static const double titleMaxWidth = 240;

  /// The gap between a pin and its name, inside the frame.
  static const double pinLabelGap = 4;

  /// The width the layout leaves for the title [title].
  static double titleWidthFor(String title) =>
      math.min(titleMaxWidth, title.length * BoundaryPortLabel.charAdvance);

  /// The width the layout leaves for a pin named [name], inside the frame's
  /// edge.
  static double pinLabelWidthFor(String name) =>
      BoundaryPortLabel.widthFor(name) + pinLabelGap;
}
