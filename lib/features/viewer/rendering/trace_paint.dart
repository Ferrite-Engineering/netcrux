// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:crux_material/crux_material.dart';
import 'package:netcrux/core/theme/netcrux_colors.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/domain/models/trace/trace_palette.dart';

/// The colour [layer] is drawn in on a canvas of [brightness]: the cone
/// accent while it is the only trace on show (one trace looks as a trace has
/// always looked), its palette slot's colour once [overlay] holds several.
/// The canvas and the trace legend both ask here, so a legend swatch is the
/// colour the canvas drew.
Color traceLayerColor(
  TraceOverlay overlay,
  TraceLayer layer,
  Brightness brightness,
) {
  if (!overlay.hasSeveralTraces) return NetcruxColors.coneAccent;
  return Color(
    traceArgb(layer.colorSlot, dark: brightness == Brightness.dark),
  );
}

/// Design-space length of one colour's stripe on a wire or outline several
/// traces share.
const double kTraceStripeLength = 6;

/// Gap between a cell several traces reach and the striped outline drawn
/// around it.
const double kTraceOutlineGap = 3;

/// Width of that outline.
const double kTraceOutlineWidth = 2.5;

/// Strokes [path] in stripes of [stripeLength], one colour of [colors] after
/// another along the path (a polyline's corners included), with [paint]'s
/// width and cap. One colour strokes the path whole.
void strokeStriped(
  Canvas canvas,
  Path path,
  List<Color> colors,
  Paint paint, {
  double stripeLength = kTraceStripeLength,
}) {
  if (colors.isEmpty) return;
  if (colors.length == 1) {
    canvas.drawPath(path, paint..color = colors.single);
    return;
  }
  for (final metric in path.computeMetrics()) {
    var start = 0.0;
    var i = 0;
    while (start < metric.length) {
      final end = math.min(start + stripeLength, metric.length);
      canvas.drawPath(
        metric.extractPath(start, end),
        paint..color = colors[i % colors.length],
      );
      start = end;
      i++;
    }
  }
}
