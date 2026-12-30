// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// An SVG export draws a high-fanout net's summary boxes and dashes the net's
// wires, as the canvas does.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/services/export/svg_exporter.dart';

final FanoutSummary _box = FanoutSummary(
  netId: 2,
  index: 0,
  driverPortId: 'port:clk',
  groupBy: FanoutGroupBy.cellType,
  groupKey: r'$dff',
  sinkPortIds: <String>[
    for (var i = 33; i <= 40; i++) 'ff$i:CLK',
  ],
  edgeIds: <String>[
    for (var k = 32; k < 40; k++) 'e_2_$k',
  ],
);

LaidOutGraph _graph() => LaidOutGraph(
  graph: SchematicGraph.empty,
  layout: NetlistLayout(
    nodes: <NodePosition>[
      NodePosition(
        id: _box.id,
        bounds: const BoundingBox(x: 200, y: 100, width: 120, height: 24),
      ),
    ],
    edges: const <EdgeRoute>[
      EdgeRoute(
        id: 'e_2_0',
        points: <LayoutPoint>[LayoutPoint(10, 10), LayoutPoint(90, 10)],
      ),
      EdgeRoute(
        id: 'e_2_fanout0',
        points: <LayoutPoint>[LayoutPoint(10, 10), LayoutPoint(196, 112)],
      ),
      EdgeRoute(
        id: 'e_3_0',
        points: <LayoutPoint>[LayoutPoint(10, 50), LayoutPoint(90, 50)],
      ),
    ],
    bounds: const BoundingBox(x: 0, y: 0, width: 400, height: 200),
    fanoutSummaries: <FanoutSummary>[_box],
  ),
);

List<String> _polylines(String svg) => <String>[
  for (final line in svg.split('\n'))
    if (line.contains('<polyline')) line,
];

void main() {
  test('the export holds each summary box with its label and count', () {
    final svg = const SvgExporter().toSvg(_graph());
    expect(svg, contains('class="fanout-summary" data-net="2" data-count="8"'));
    // The card behind and the box in front.
    expect(
      svg,
      contains('<rect x="203.00" y="97.00" width="120.00" height="24.00"'),
    );
    expect(
      svg,
      contains('<rect x="200.00" y="100.00" width="120.00" height="24.00"'),
    );
    expect(svg, contains('>DFF ×8</text>'));
  });

  test('the label is the one the caller gives', () {
    final svg = const SvgExporter().toSvg(
      _graph(),
      fanoutLabel: (summary) => 'Takt ${summary.count}',
    );
    expect(svg, contains('>Takt 8</text>'));
  });

  test('the net with a box is dashed, every other net solid', () {
    final lines = _polylines(const SvgExporter().toSvg(_graph()));
    expect(lines, hasLength(3));
    expect(lines[0], contains('stroke-dasharray="6.00 4.00"'));
    expect(lines[1], contains('stroke-dasharray="6.00 4.00"'));
    expect(lines[2], isNot(contains('stroke-dasharray')));
  });

  test('a layout without boxes exports as before', () {
    final svg = const SvgExporter().toSvg(
      LaidOutGraph(
        graph: SchematicGraph.empty,
        layout: _graph().layout.copyWith(
          fanoutSummaries: const <FanoutSummary>[],
        ),
      ),
    );
    expect(svg, isNot(contains('fanout-summary')));
    expect(svg, isNot(contains('stroke-dasharray')));
  });
}
