// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Save as SVG of a cone view that crossed a module boundary (netcrux#104):
// each module frame is written under the cells, with its title and its pins
// and their names.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/services/export/svg_exporter.dart';

void main() {
  const mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');
  const graph = SchematicGraph(
    moduleName: 'top',
    cells: <SchematicCell>[
      SchematicCell(
        id: 'top.u_mid.g_and',
        kind: CellKind.andGate,
        type: r'$and',
        label: 'g_and',
        ports: <SchematicPort>[],
      ),
    ],
    boundaryPorts: <SchematicBoundaryPort>[],
    edges: <SchematicEdge>[],
  );
  const laidOut = LaidOutGraph(
    graph: graph,
    layout: NetlistLayout(
      nodes: <NodePosition>[
        NodePosition(
          id: 'u_mid',
          bounds: BoundingBox(x: 10, y: 20, width: 200, height: 100),
          ports: <String, BoundingBox>{
            'u_mid:a': BoundingBox(x: -4, y: 40, width: 4, height: 4),
            'u_mid:y': BoundingBox(x: 200, y: 40, width: 4, height: 4),
          },
        ),
        NodePosition(
          id: 'top.u_mid.g_and',
          bounds: BoundingBox(x: 60, y: 50, width: 80, height: 40),
        ),
      ],
      edges: <EdgeRoute>[],
      bounds: BoundingBox(x: 0, y: 0, width: 260, height: 140),
    ),
    cone: ConeViewExtent(
      request: ConeViewRequest(
        scope: HierarchyNode(path: <String>[], moduleName: 'top'),
        root: SelectedElement.cell(cellId: 'g_out'),
      ),
      scopeCellCount: 3,
      frames: <ConeFrame>[
        ConeFrame(
          id: 'u_mid',
          instanceName: 'u_mid',
          moduleName: 'mid',
          scope: mid,
          pins: <SchematicPort>[
            SchematicPort(
              id: 'u_mid:a',
              name: 'a',
              direction: PortDirection.input,
              side: SchematicPortSide.west,
            ),
            SchematicPort(
              id: 'u_mid:y',
              name: 'y',
              direction: PortDirection.output,
              side: SchematicPortSide.east,
            ),
          ],
        ),
      ],
    ),
  );

  test('frames are written under the cells with title and pins', () {
    final svg = const SvgExporter().toSvg(laidOut);
    final frame = svg.indexOf('class="cone-frame"');
    final cell = svg.indexOf('g_and</text>');
    expect(frame, isNonNegative);
    expect(cell, greaterThan(frame), reason: 'the frame is drawn first');
    expect(
      svg,
      contains(
        '<rect class="cone-frame" x="10.00" y="20.00" width="200.00" '
        'height="100.00"',
      ),
    );
    expect(svg, contains('>u_mid (mid)</text>'));
    expect('class="cone-frame-pin"'.allMatches(svg), hasLength(2));
    // a on the west edge named inside from the left, y on the east named
    // inside from the right.
    expect(svg, contains('text-anchor="start" dominant-baseline="middle"'));
    expect(svg, contains('>a</text>'));
    expect(svg, contains('>y</text>'));
  });

  test('a layout with no frames writes none', () {
    final whole = LaidOutGraph(graph: graph, layout: laidOut.layout);
    expect(const SvgExporter().toSvg(whole), isNot(contains('cone-frame')));
  });
}
