// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The overlay in an SVG export: with no marks the document is byte for byte
// what it was, and with marks the file carries the overlay's own colours,
// widths, fill and opacity, its labels and its badges, each mark named by
// its kind, path and severity.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/services/export/svg_exporter.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

LaidOutGraph _graph() {
  const graph = SchematicGraph(
    moduleName: 'top',
    cells: <SchematicCell>[
      SchematicCell(
        id: 'u_and',
        kind: CellKind.andGate,
        type: r'$and',
        label: 'u_and',
        ports: <SchematicPort>[
          SchematicPort(
            id: 'u_and:Y',
            name: 'Y',
            direction: PortDirection.output,
            side: SchematicPortSide.east,
          ),
        ],
      ),
    ],
    boundaryPorts: <SchematicBoundaryPort>[
      SchematicBoundaryPort(
        id: 'port:y',
        name: 'y',
        direction: PortDirection.output,
        width: 1,
      ),
    ],
    edges: <SchematicEdge>[
      SchematicEdge(
        id: 'e0',
        sourcePortId: 'u_and:Y',
        targetPortId: 'port:y',
        netId: 4,
      ),
    ],
  );
  const layout = NetlistLayout(
    nodes: <NodePosition>[
      NodePosition(
        id: 'u_and',
        bounds: BoundingBox(x: 20, y: 30, width: 80, height: 60),
        ports: <String, BoundingBox>{
          'u_and:Y': BoundingBox(x: 80, y: 28, width: 4, height: 4),
        },
      ),
      NodePosition(
        id: 'port:y',
        bounds: BoundingBox(x: 160, y: 30, width: 16, height: 16),
      ),
    ],
    edges: <EdgeRoute>[
      EdgeRoute(
        id: 'e0',
        points: <LayoutPoint>[LayoutPoint(100, 60), LayoutPoint(160, 38)],
      ),
    ],
    bounds: BoundingBox(x: 0, y: 0, width: 200, height: 120),
  );
  return const LaidOutGraph(graph: graph, layout: layout);
}

void main() {
  const exporter = SvgExporter();
  const names = SvgExportNames(scope: 'top', nets: <int, String>{4: 'y'});

  test('no marks: the same bytes as an export without the argument', () {
    // An empty set built at run time, not the default constant.
    final none = NetOverlayScopeMarks(
      nets: Map<int, NetOverlayLook>.identity(),
    );
    expect(
      exporter.toSvg(_graph(), names: names, overlay: none),
      exporter.toSvg(_graph(), names: names),
    );
    expect(exporter.toSvg(_graph()), isNot(contains('overlay')));
  });

  test('marks carry their colours, widths, fill, labels and badges', () {
    const marks = NetOverlayScopeMarks(
      cells: <String, NetOverlayLook>{
        'u_and': NetOverlayLook(
          color: 0xffd62728,
          width: 3,
          fill: 0x40d62728,
          label: 'FSM',
          severity: NetOverlaySeverity.error,
        ),
      },
      nets: <int, NetOverlayLook>{
        4: NetOverlayLook(color: 0x8000ff00, width: 4),
      },
      pins: <String, NetOverlayLook>{
        'u_and:Y': NetOverlayLook(severity: NetOverlaySeverity.warning),
      },
      ports: <String, NetOverlayLook>{
        'port:y': NetOverlayLook(width: 1.5),
      },
    );
    final svg = exporter.toSvg(_graph(), names: names, overlay: marks);
    final plain = exporter.toSvg(_graph(), names: names);
    // Everything before the overlay is the plain export's.
    final at = svg.indexOf('  <g class="overlay">');
    expect(at, greaterThan(0));
    expect(plain.startsWith(svg.substring(0, at)), isTrue);

    // The cell: outline 4 units outside its 20,30 80x60 body, in its colour
    // and width, tinted by its fill (alpha 0x40 = 64/255 = 0.25).
    expect(
      svg,
      contains(
        '<g class="overlay-mark" data-kind="cell" data-path="top.u_and" '
        'data-severity="error">',
      ),
    );
    expect(
      svg,
      contains(
        '<rect x="16.00" y="26.00" width="88.00" height="68.00" '
        'fill="#d62728" fill-opacity="0.25" stroke="#d62728" '
        'stroke-width="3.00" />',
      ),
    );
    expect(svg, contains('class="overlay-label"'));
    expect(svg, contains('>FSM</text>'));
    expect(
      svg,
      contains(
        '<circle class="overlay-badge" cx="104.00" cy="26.00" r="5.00" '
        'fill="#d62728"',
      ),
    );
    // The net: its wire again in its colour, width and opacity (0x80 =
    // 128/255 = 0.50).
    expect(
      svg,
      contains('<g class="overlay-mark" data-kind="net" data-path="top.y">'),
    );
    expect(
      svg,
      contains(
        '<polyline points="100.00,60.00 160.00,38.00" fill="none" '
        'stroke="#00ff00" stroke-opacity="0.50" stroke-width="4.00" '
        'stroke-linecap="round" />',
      ),
    );
    // The pin: a dot at 20+80+2, 30+28+2 in the warning colour.
    expect(
      svg,
      contains(
        '<g class="overlay-mark" data-kind="pin" data-path="top.u_and.Y" '
        'data-severity="warning">',
      ),
    );
    expect(
      svg,
      contains('<circle cx="102.00" cy="60.00" r="3.50" fill="#ff7f0e" />'),
    );
    // The module port: a width and no colour is the default colour.
    expect(
      svg,
      contains('<g class="overlay-mark" data-kind="port" data-path="top.y">'),
    );
    expect(svg, contains('stroke="#1f77b4" stroke-width="1.50"'));
  });

  test('a document of frames carries each frame its own marks', () {
    const marks = NetOverlayScopeMarks(
      cells: <String, NetOverlayLook>{
        'u_and': NetOverlayLook(color: 0xff123456),
      },
    );
    final doc = exporter.toDocument(<SvgExportFrame>[
      SvgExportFrame(graph: _graph(), names: names, overlay: marks),
      SvgExportFrame(graph: _graph(), names: names),
    ]);
    expect(RegExp('class="overlay"').allMatches(doc), hasLength(1));
    expect(doc, contains('stroke="#123456"'));
  });
}
