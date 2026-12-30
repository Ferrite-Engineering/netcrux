// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Several traces in an SVG export (netcrux#107): each trace's colour is
// written, a wire two traces share is one dashed polyline per colour with
// the dashes staggered, a cell two traces reach is outlined just outside its
// body in both colours, a legend line can carry a swatch, and with no traces
// the export is what it always was. Expected geometry is worked out by hand
// from the layout below: stripes of 6, so with two colours each dashes 6 and
// gaps 6, the second offset by -6; the shared cell (x 150, y 40, 60 × 50)
// outlined 3 outside it.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/services/schematic_export_controller.dart';
import 'package:netcrux/services/export/svg_exporter.dart';

void main() {
  SchematicCell cell(String id) => SchematicCell(
    id: id,
    kind: CellKind.generic,
    type: 'box',
    ports: const <SchematicPort>[],
  );
  final laidOut = LaidOutGraph(
    graph: SchematicGraph(
      moduleName: 'top',
      cells: <SchematicCell>[cell('a'), cell('b'), cell('c')],
      boundaryPorts: const <SchematicBoundaryPort>[],
      edges: const <SchematicEdge>[
        SchematicEdge(
          id: 'e0',
          sourcePortId: 'a:Y',
          targetPortId: 'b:A',
          netId: 3,
        ),
        SchematicEdge(
          id: 'e1',
          sourcePortId: 'b:Y',
          targetPortId: 'c:A',
          netId: 4,
        ),
      ],
    ),
    layout: const NetlistLayout(
      nodes: <NodePosition>[
        NodePosition(
          id: 'a',
          bounds: BoundingBox(x: 20, y: 40, width: 60, height: 50),
        ),
        NodePosition(
          id: 'b',
          bounds: BoundingBox(x: 150, y: 40, width: 60, height: 50),
        ),
        NodePosition(
          id: 'c',
          bounds: BoundingBox(x: 280, y: 40, width: 60, height: 50),
        ),
      ],
      edges: <EdgeRoute>[
        EdgeRoute(
          id: 'e0',
          points: <LayoutPoint>[LayoutPoint(80, 65), LayoutPoint(150, 65)],
        ),
        EdgeRoute(
          id: 'e1',
          points: <LayoutPoint>[LayoutPoint(210, 65), LayoutPoint(280, 65)],
        ),
      ],
      bounds: BoundingBox(x: 0, y: 0, width: 360, height: 130),
    ),
  );
  const blue = '#56B4E9';
  const vermillion = '#D55E00';
  const traces = <SvgExportTrace>[
    SvgExportTrace(
      color: blue,
      cellIds: <String>{'a', 'b'},
      edgeIds: <String>{'e0'},
    ),
    SvgExportTrace(
      color: vermillion,
      cellIds: <String>{'b', 'c'},
      edgeIds: <String>{'e0', 'e1'},
    ),
  ];

  test('the export carries both colours', () {
    final svg = const SvgExporter().toSvg(laidOut, traces: traces);
    expect(svg, contains('<g class="traces">'));
    expect(svg, contains('stroke="$blue"'));
    expect(svg, contains('stroke="$vermillion"'));
  });

  test('a wire one trace lights is stroked solid in its colour', () {
    final svg = const SvgExporter().toSvg(laidOut, traces: traces);
    expect(
      svg,
      contains(
        '<polyline class="trace" points="210.00,65.00 280.00,65.00" '
        'fill="none" stroke-width="2" stroke-linecap="round" '
        'stroke="$vermillion" />',
      ),
    );
  });

  test('a wire two traces share is striped, the second colour offset', () {
    final svg = const SvgExporter().toSvg(laidOut, traces: traces);
    const pts = 'points="80.00,65.00 150.00,65.00"';
    expect(
      svg,
      contains(
        '<polyline class="trace" $pts fill="none" stroke-width="2" '
        'stroke-linecap="butt" stroke="$blue" stroke-dasharray="6.00 6.00" '
        'stroke-dashoffset="0.00" />',
      ),
    );
    expect(
      svg,
      contains(
        '<polyline class="trace" $pts fill="none" stroke-width="2" '
        'stroke-linecap="butt" stroke="$vermillion" '
        'stroke-dasharray="6.00 6.00" stroke-dashoffset="-6.00" />',
      ),
    );
  });

  test('a cell two traces reach is outlined outside its body in both', () {
    final svg = const SvgExporter().toSvg(laidOut, traces: traces);
    for (final color in <String>[blue, vermillion]) {
      expect(
        svg,
        contains(
          '<rect class="trace" x="147.00" y="37.00" width="66.00" '
          'height="56.00" fill="none" stroke-width="2.5" stroke="$color"',
        ),
      );
    }
    // A cell one trace reaches is outlined on its body.
    expect(
      svg,
      contains(
        '<rect class="trace" x="20.00" y="40.00" width="60.00" '
        'height="50.00" fill="none" stroke-width="2" stroke="$blue" />',
      ),
    );
  });

  test('no traces: no trace marks, the export as before', () {
    final plain = const SvgExporter().toSvg(laidOut);
    expect(plain, isNot(contains('class="traces"')));
    expect(plain, isNot(contains('class="trace"')));
    // An empty list (what the app passes for one trace) is the same file.
    final noTraces = <SvgExportTrace>[];
    expect(const SvgExporter().toSvg(laidOut, traces: noTraces), plain);
  });

  test('a document draws each frame its traces and a swatch per line', () {
    final doc = const SvgExporter().toDocument(
      <SvgExportFrame>[SvgExportFrame(graph: laidOut, traces: traces)],
      legend: const <String>['cone of a', 'cone of c', 'net n'],
      legendColors: const <String?>[blue, vermillion, null],
    );
    expect(doc, contains('<g class="traces">'));
    expect(
      RegExp('<line class="legend-trace"[^>]*stroke="$blue"').hasMatch(doc),
      isTrue,
    );
    expect(
      RegExp(
        '<line class="legend-trace"[^>]*stroke="$vermillion"',
      ).hasMatch(doc),
      isTrue,
    );
    expect(RegExp('class="legend-trace"').allMatches(doc), hasLength(2));
  });

  group('the app export', () {
    TraceLayer layer(String root, int slot, Set<String> cells) => TraceLayer(
      root: SelectedElementCell(cellId: root),
      rootLabel: root,
      source: TraceSource.fanTrace,
      mode: TraceOverlayMode.fanin,
      colorSlot: slot,
      members: TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: cells,
        highlightedEdgeIds: const <String>{},
        highlightedBoundaryPortIds: const <String>{},
      ),
    );

    test('several traces on show are exported in their slot colours', () {
      final overlay = TraceOverlay.ofLayers(<TraceLayer>[
        layer('a', 0, <String>{'a'}),
        layer('c', 1, <String>{'c'}),
      ]);
      final dark = SchematicExportController.svgExportTracesOf(
        overlay,
        dark: true,
      );
      expect(dark.map((t) => t.color), <String>[blue, vermillion]);
      expect(dark.first.cellIds, <String>{'a'});
      final light = SchematicExportController.svgExportTracesOf(
        overlay,
        dark: false,
      );
      expect(light.map((t) => t.color), <String>['#0072B2', vermillion]);
    });

    test('one trace, or none, is exported plain', () {
      expect(
        SchematicExportController.svgExportTracesOf(
          TraceOverlay.ofLayers(<TraceLayer>[
            layer('a', 0, <String>{'a'}),
          ]),
          dark: true,
        ),
        isEmpty,
      );
      expect(
        SchematicExportController.svgExportTracesOf(
          TraceOverlay.empty,
          dark: true,
        ),
        isEmpty,
      );
    });
  });
}
