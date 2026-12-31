// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The canvas draws a high-fanout net's summary boxes as a stack of cards
// with their labels, and the net's wires dashed.
//
// Regenerate: `flutter test --update-goldens \
//   test/features/viewer/rendering/fanout_summary_golden_test.dart`

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';

FanoutSummary _box(int index, String type, int first, int count) =>
    FanoutSummary(
      netId: 2,
      index: index,
      driverPortId: 'port:clk',
      groupBy: FanoutGroupBy.cellType,
      groupKey: type,
      sinkPortIds: <String>[
        for (var i = first; i < first + count; i++) 'ff$i:CLK',
      ],
      edgeIds: <String>[
        for (var k = first; k < first + count; k++) 'e_2_$k',
      ],
    );

/// A clock port with two flops wired, a data wire of another net, and a
/// stack of two summary boxes (`DFF ×812`, `SDFF ×30`).
LaidOutGraph _graph() {
  SchematicCell flop(String id) => SchematicCell(
    id: id,
    kind: CellKind.flipFlop,
    type: r'$dff',
    ports: <SchematicPort>[
      SchematicPort(
        id: '$id:CLK',
        name: 'CLK',
        direction: PortDirection.input,
        side: SchematicPortSide.west,
      ),
    ],
  );
  NodePosition node(String id, double y) => NodePosition(
    id: id,
    bounds: BoundingBox(x: 140, y: y, width: 60, height: 40),
    ports: <String, BoundingBox>{
      '$id:CLK': const BoundingBox(x: -4, y: 18, width: 4, height: 4),
    },
  );
  final boxes = <FanoutSummary>[
    _box(0, r'$dff', 2, 812),
    _box(1, r'$sdff', 814, 30),
  ];
  return LaidOutGraph(
    graph: SchematicGraph(
      moduleName: 'top',
      cells: <SchematicCell>[flop('ff0'), flop('ff1')],
      boundaryPorts: const <SchematicBoundaryPort>[
        SchematicBoundaryPort(
          id: 'port:clk',
          name: 'clk',
          direction: PortDirection.input,
          width: 1,
        ),
      ],
      edges: const <SchematicEdge>[
        SchematicEdge(
          id: 'e_2_0',
          sourcePortId: 'port:clk',
          targetPortId: 'ff0:CLK',
          netId: 2,
        ),
        SchematicEdge(
          id: 'e_2_1',
          sourcePortId: 'port:clk',
          targetPortId: 'ff1:CLK',
          netId: 2,
        ),
      ],
    ),
    layout: NetlistLayout(
      nodes: <NodePosition>[
        const NodePosition(
          id: 'port:clk',
          bounds: BoundingBox(x: 10, y: 92, width: 16, height: 16),
        ),
        node('ff0', 20),
        node('ff1', 80),
        NodePosition(
          id: boxes[0].id,
          bounds: const BoundingBox(x: 140, y: 140, width: 120, height: 24),
        ),
        NodePosition(
          id: boxes[1].id,
          bounds: const BoundingBox(x: 140, y: 172, width: 120, height: 24),
        ),
      ],
      edges: const <EdgeRoute>[
        EdgeRoute(
          id: 'e_2_0',
          points: <LayoutPoint>[
            LayoutPoint(26, 100),
            LayoutPoint(80, 100),
            LayoutPoint(80, 40),
            LayoutPoint(136, 40),
          ],
        ),
        EdgeRoute(
          id: 'e_2_1',
          points: <LayoutPoint>[
            LayoutPoint(26, 100),
            LayoutPoint(136, 100),
          ],
        ),
        EdgeRoute(
          id: 'e_2_fanout0',
          points: <LayoutPoint>[
            LayoutPoint(26, 100),
            LayoutPoint(80, 100),
            LayoutPoint(80, 152),
            LayoutPoint(136, 152),
          ],
        ),
        EdgeRoute(
          id: 'e_2_fanout1',
          points: <LayoutPoint>[
            LayoutPoint(26, 100),
            LayoutPoint(80, 100),
            LayoutPoint(80, 184),
            LayoutPoint(136, 184),
          ],
        ),
        EdgeRoute(
          id: 'e_3_0',
          points: <LayoutPoint>[
            LayoutPoint(200, 40),
            LayoutPoint(290, 40),
          ],
        ),
      ],
      bounds: const BoundingBox(x: 0, y: 0, width: 300, height: 210),
      fanoutSummaries: boxes,
    ),
  );
}

void main() {
  testWidgets('summary boxes and dashed wires of a high-fanout net', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 600,
              height: 420,
              child: SchematicCanvas(
                laidOut: _graph(),
                transform: const ViewportTransform(
                  zoom: 2,
                  offset: Offset.zero,
                ),
                statsSink: const NoopRenderStatsSink(),
                theme: ThemeData.light(useMaterial3: true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(SchematicCanvas),
      matchesGoldenFile('goldens/fanout_summary_boxes.png'),
    );
  });

  test('a dashed path leaves gaps along its length', () {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(100, 0);
    final dashes = dashedPath(path).computeMetrics().toList();
    // 100 units of 6 on, 4 off: dashes start at 0, 10, ..., 90.
    expect(dashes, hasLength(10));
    expect(dashes.first.length, closeTo(6, 1e-3));
    final total = dashes.fold<double>(0, (sum, m) => sum + m.length);
    expect(total, closeTo(60, 1e-3));
  });
}
