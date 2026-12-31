// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' as ui;

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';

/// Several traces at once on the canvas (netcrux#107).
///
/// The golden: two traces over a four-cell chain. Trace A (fan-out of ff0)
/// reaches ff0 and ff1 over wire e0; trace B (fan-in of ff2) reaches ff1 and
/// ff2 over e0 and e1. So e0 and ff1 are shared: e0 is striped in both
/// colours and ff1 wears a striped outline, while e1 and ff2 are B's colour
/// alone, ff0 is A's alone, and ff3 (in neither) is dimmed. Drawn in the mid
/// band, which has no text, so the pixels do not depend on font hinting.
///
/// The identity test: one trace added through the notifier (one layer) paints
/// exactly the pixels the same membership set whole paints, which is what
/// every committed painter golden pins.
///
/// Regenerate: `flutter test --update-goldens \
///   test/features/viewer/rendering/multi_trace_golden_test.dart`
LaidOutGraph _chain4() {
  SchematicCell cell(String id) => SchematicCell(
    id: id,
    kind: CellKind.flipFlop,
    type: r'$_DFF_P_',
    ports: <SchematicPort>[
      SchematicPort(
        id: '$id:D',
        name: 'D',
        direction: PortDirection.input,
        side: SchematicPortSide.west,
      ),
      SchematicPort(
        id: '$id:Q',
        name: 'Q',
        direction: PortDirection.output,
        side: SchematicPortSide.east,
      ),
    ],
  );
  SchematicEdge edge(String id, String from, String to, int net) =>
      SchematicEdge(
        id: id,
        sourcePortId: '$from:Q',
        targetPortId: '$to:D',
        netId: net,
      );
  final graph = SchematicGraph(
    moduleName: 'chain4',
    cells: <SchematicCell>[cell('ff0'), cell('ff1'), cell('ff2'), cell('ff3')],
    boundaryPorts: const <SchematicBoundaryPort>[],
    edges: <SchematicEdge>[
      edge('e0', 'ff0', 'ff1', 3),
      edge('e1', 'ff1', 'ff2', 4),
      edge('e2', 'ff2', 'ff3', 5),
    ],
  );
  NodePosition node(String id, double x) => NodePosition(
    id: id,
    bounds: BoundingBox(x: x, y: 40, width: 60, height: 50),
    ports: <String, BoundingBox>{
      '$id:D': const BoundingBox(x: 0, y: 22, width: 4, height: 4),
      '$id:Q': const BoundingBox(x: 56, y: 22, width: 4, height: 4),
    },
  );
  EdgeRoute route(String id, double x0, double x1) => EdgeRoute(
    id: id,
    points: <LayoutPoint>[LayoutPoint(x0, 65), LayoutPoint(x1, 65)],
  );
  final layout = NetlistLayout(
    nodes: <NodePosition>[
      node('ff0', 20),
      node('ff1', 150),
      node('ff2', 280),
      node('ff3', 410),
    ],
    edges: <EdgeRoute>[
      route('e0', 80, 150),
      route('e1', 210, 280),
      route('e2', 340, 410),
    ],
    bounds: const BoundingBox(x: 0, y: 0, width: 490, height: 130),
  );
  return LaidOutGraph(graph: graph, layout: layout);
}

TraceOverlay _members(
  Set<String> cells,
  Set<String> edges,
  TraceOverlayMode mode,
) => TraceOverlay(
  mode: mode,
  highlightedCellIds: cells,
  highlightedEdgeIds: edges,
  highlightedBoundaryPortIds: const <String>{},
);

TraceLayer _layer(
  String root,
  int slot,
  Set<String> cells,
  Set<String> edges,
  TraceOverlayMode mode,
) => TraceLayer(
  root: SelectedElementCell(cellId: root),
  rootLabel: root,
  source: TraceSource.fanTrace,
  mode: mode,
  colorSlot: slot,
  members: _members(cells, edges, mode),
);

final TraceLayer _traceA = _layer(
  'ff0',
  0,
  <String>{'ff0', 'ff1'},
  <String>{'e0'},
  TraceOverlayMode.fanout,
);

final TraceLayer _traceB = _layer(
  'ff2',
  1,
  <String>{'ff1', 'ff2'},
  <String>{'e0', 'e1'},
  TraceOverlayMode.fanin,
);

Widget _canvas(TraceOverlay overlay, {Key? key}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: RepaintBoundary(
        key: key,
        child: SizedBox(
          width: 380,
          height: 110,
          child: SchematicCanvas(
            laidOut: _chain4(),
            transform: const ViewportTransform(
              zoom: 0.74,
              offset: Offset(8, 4),
            ),
            overlay: overlay,
            statsSink: const NoopRenderStatsSink(),
            theme: ThemeData.dark(useMaterial3: true),
          ),
        ),
      ),
    ),
  ),
);

Future<ui.Image> _capture(WidgetTester tester, Key key) async {
  final image = await tester.runAsync(
    () => captureImage(tester.element(find.byKey(key))),
  );
  return image!;
}

void main() {
  testWidgets('two overlapping traces: shared wire striped, shared cell '
      'outlined', (tester) async {
    await tester.pumpWidget(
      _canvas(TraceOverlay.ofLayers(<TraceLayer>[_traceA, _traceB])),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(SchematicCanvas),
      matchesGoldenFile('goldens/multi_trace_overlap.png'),
    );
  });

  testWidgets('one trace as a layer paints exactly what one overlay paints', (
    tester,
  ) async {
    const key = ValueKey<String>('canvas');
    final flat = _traceB.members;
    await tester.pumpWidget(_canvas(flat, key: key));
    await tester.pumpAndSettle();
    final expected = await _capture(tester, key);

    await tester.pumpWidget(
      _canvas(TraceOverlay.ofLayers(<TraceLayer>[_traceB]), key: key),
    );
    await tester.pumpAndSettle();
    final actual = await _capture(tester, key);
    await expectLater(actual, matchesReferenceImage(expected));
  });

  testWidgets('two traces paint differently from their union as one', (
    tester,
  ) async {
    // The colours are drawn at all: the union set whole (the cone accent
    // everywhere) is not what two traces paint.
    const key = ValueKey<String>('canvas');
    final layered = TraceOverlay.ofLayers(<TraceLayer>[_traceA, _traceB]);
    final union = TraceOverlay(
      mode: layered.mode,
      highlightedCellIds: layered.highlightedCellIds,
      highlightedEdgeIds: layered.highlightedEdgeIds,
      highlightedBoundaryPortIds: layered.highlightedBoundaryPortIds,
    );
    await tester.pumpWidget(_canvas(union, key: key));
    await tester.pumpAndSettle();
    final unionImage = await _capture(tester, key);

    await tester.pumpWidget(_canvas(layered, key: key));
    await tester.pumpAndSettle();
    final layeredImage = await _capture(tester, key);
    final bytes = await tester.runAsync(
      () => Future.wait([unionImage.toByteData(), layeredImage.toByteData()]),
    );
    expect(
      bytes![0]!.buffer.asUint8List(),
      isNot(equals(bytes[1]!.buffer.asUint8List())),
    );
  });
}
