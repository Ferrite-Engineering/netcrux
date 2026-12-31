// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Under a trace overlay a summary box is lit when the wire of a sink it
// stands for is in the trace. Its own wire (e_<net>_fanout<k>) is never in
// the trace, so it must be lit by the same test: otherwise it is dimmed
// while its box is lit, and in filter view the box floats with no wire.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/netcrux_colors.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';

/// The summary box: the sinks ff5 and ff6 of net 2, whose wires e_2_5 and
/// e_2_6 the graph holds and the layout does not route.
const FanoutSummary _box = FanoutSummary(
  netId: 2,
  index: 0,
  driverPortId: 'port:clk',
  groupBy: FanoutGroupBy.cellType,
  groupKey: r'$dff',
  sinkPortIds: <String>['ff5:CLK', 'ff6:CLK'],
  edgeIds: <String>['e_2_5', 'e_2_6'],
);

/// clk drives ff0 (routed, e_2_0) and the box (its wire e_2_fanout0, which
/// ends at y = 152); ff0's Q drives net 3 (e_3_0, at y = 40 from x = 200).
LaidOutGraph _graph() {
  const graph = SchematicGraph(
    moduleName: 'top',
    cells: <SchematicCell>[
      SchematicCell(
        id: 'ff0',
        kind: CellKind.flipFlop,
        type: r'$dff',
        ports: <SchematicPort>[
          SchematicPort(
            id: 'ff0:CLK',
            name: 'CLK',
            direction: PortDirection.input,
            side: SchematicPortSide.west,
          ),
          SchematicPort(
            id: 'ff0:Q',
            name: 'Q',
            direction: PortDirection.output,
            side: SchematicPortSide.east,
          ),
        ],
      ),
    ],
    boundaryPorts: <SchematicBoundaryPort>[
      SchematicBoundaryPort(
        id: 'port:clk',
        name: 'clk',
        direction: PortDirection.input,
        width: 1,
      ),
      SchematicBoundaryPort(
        id: 'port:q',
        name: 'q',
        direction: PortDirection.output,
        width: 1,
      ),
    ],
    edges: <SchematicEdge>[
      SchematicEdge(
        id: 'e_2_0',
        sourcePortId: 'port:clk',
        targetPortId: 'ff0:CLK',
        netId: 2,
      ),
      SchematicEdge(
        id: 'e_2_5',
        sourcePortId: 'port:clk',
        targetPortId: 'ff5:CLK',
        netId: 2,
      ),
      SchematicEdge(
        id: 'e_2_6',
        sourcePortId: 'port:clk',
        targetPortId: 'ff6:CLK',
        netId: 2,
      ),
      SchematicEdge(
        id: 'e_3_0',
        sourcePortId: 'ff0:Q',
        targetPortId: 'port:q',
        netId: 3,
      ),
    ],
  );
  return LaidOutGraph(
    graph: graph,
    layout: NetlistLayout(
      nodes: <NodePosition>[
        const NodePosition(
          id: 'port:clk',
          bounds: BoundingBox(x: 10, y: 92, width: 16, height: 16),
        ),
        const NodePosition(
          id: 'ff0',
          bounds: BoundingBox(x: 140, y: 20, width: 60, height: 40),
        ),
        const NodePosition(
          id: 'port:q',
          bounds: BoundingBox(x: 290, y: 32, width: 16, height: 16),
        ),
        NodePosition(
          id: _box.id,
          bounds: const BoundingBox(x: 140, y: 140, width: 120, height: 24),
        ),
      ],
      edges: <EdgeRoute>[
        const EdgeRoute(
          id: 'e_2_0',
          points: <LayoutPoint>[
            LayoutPoint(26, 100),
            LayoutPoint(80, 100),
            LayoutPoint(80, 40),
            LayoutPoint(136, 40),
          ],
        ),
        EdgeRoute(
          id: _box.wireId,
          points: const <LayoutPoint>[
            LayoutPoint(26, 100),
            LayoutPoint(80, 100),
            LayoutPoint(80, 152),
            LayoutPoint(136, 152),
          ],
        ),
        const EdgeRoute(
          id: 'e_3_0',
          points: <LayoutPoint>[LayoutPoint(200, 40), LayoutPoint(290, 40)],
        ),
      ],
      bounds: const BoundingBox(x: 0, y: 0, width: 320, height: 200),
      fanoutSummaries: const <FanoutSummary>[_box],
    ),
  );
}

/// A fan-out trace from clk that reaches ff0 and the boxed ff5, but not
/// net 3.
const TraceOverlay _trace = TraceOverlay(
  mode: TraceOverlayMode.fanout,
  highlightedCellIds: <String>{'ff0', 'ff5'},
  highlightedEdgeIds: <String>{'e_2_0', 'e_2_5'},
  highlightedBoundaryPortIds: <String>{'port:clk'},
);

/// The stroked paths painted under [_trace], by colour: whether a path in
/// the cone accent reaches down to the box's wire (y = 152), and whether
/// anything is stroked to the right of ff0 at net 3's height.
({bool boxWireLit, bool net3Drawn, bool boxDrawn}) _paint({
  required bool filterView,
}) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: _graph(),
    transform: ViewportTransform.identity,
    theme: ThemeData.light(),
    overlay: _trace,
    filterViewMode: filterView,
    statsSink: const NoopRenderStatsSink(),
  )..layout(BoxConstraints.tight(const Size(400, 220)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  final canvas = context.canvas as TestRecordingCanvas;
  final accent = NetcruxColors.coneAccent.toARGB32();
  var boxWireLit = false;
  var net3Drawn = false;
  var boxDrawn = false;
  for (final recorded in canvas.invocations) {
    final invocation = recorded.invocation;
    if (invocation.memberName == #drawPath) {
      final path = invocation.positionalArguments[0] as Path;
      final paint = invocation.positionalArguments[1] as Paint;
      final bounds = path.getBounds();
      if (paint.color.toARGB32() == accent && (bounds.bottom - 152).abs() < 1) {
        boxWireLit = true;
      }
      if (bounds.left >= 199 && (bounds.top - 40).abs() < 1) {
        net3Drawn = true;
      }
    }
    if (invocation.memberName == #drawRRect) {
      final rrect = invocation.positionalArguments[0] as RRect;
      if ((rrect.top - 140).abs() < 1 && (rrect.left - 140).abs() < 1) {
        boxDrawn = true;
      }
    }
  }
  return (boxWireLit: boxWireLit, net3Drawn: net3Drawn, boxDrawn: boxDrawn);
}

void main() {
  test(
    'filter view: a lit box keeps its wire, lit, and the rest is hidden',
    () {
      final result = _paint(filterView: true);
      expect(result.boxDrawn, isTrue, reason: 'the box of the traced ff5');
      expect(result.boxWireLit, isTrue, reason: "the box's wire to its net");
      expect(result.net3Drawn, isFalse, reason: 'net 3 is not in the trace');
    },
  );

  test('dim view: a lit box has its wire in the cone accent, not dimmed', () {
    final result = _paint(filterView: false);
    expect(result.boxDrawn, isTrue);
    expect(result.boxWireLit, isTrue);
    expect(result.net3Drawn, isTrue, reason: 'dimmed, not hidden');
  });
}
