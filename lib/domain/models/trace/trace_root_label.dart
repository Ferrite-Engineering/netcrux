// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';

/// The name the trace legend writes for a trace started from [root] on
/// [laidOut]: a cell by its label, a cell pin as `<cell>.<pin>`, a module
/// port by its name, and a wire by the pin that drives it.
String traceRootLabel(SelectedElement root, LaidOutGraph laidOut) {
  final graph = laidOut.graph;
  String cellLabel(String cellId) {
    for (final cell in graph.cells) {
      if (cell.id == cellId) return cell.displayLabel;
    }
    return cellId;
  }

  String pinLabel(String pinId) {
    if (pinId.startsWith('port:')) return pinId.substring(5);
    final cell = cellIdOfPinId(pinId);
    if (cell == null) return pinId;
    return '${cellLabel(cell)}.${pinId.substring(cell.length + 1)}';
  }

  return switch (root) {
    SelectedElementNone() => '',
    SelectedElementCell(:final cellId) => cellLabel(cellId),
    SelectedElementPort(:final cellId, :final portName) =>
      '${cellLabel(cellId)}.$portName',
    SelectedElementBoundaryPort(:final portName) => portName,
    SelectedElementWire(:final edgeId) => switch (graph.findEdge(edgeId)) {
      final edge? => pinLabel(edge.sourcePortId),
      null => edgeId,
    },
  };
}
