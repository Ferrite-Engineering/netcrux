// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/domain/models/trace/trace_palette.dart';
import 'package:netcrux/domain/models/trace/trace_root_label.dart';

/// The trace palette's colour order. Expected values are Okabe and Ito's
/// colour-universal-design set as their 2008 paper lists it (sky blue
/// 86,180,233; vermillion 213,94,0; bluish green 0,158,115; reddish purple
/// 204,121,167; yellow 240,228,66; blue 0,114,178), written out by hand, not
/// read from the palette under test.
void main() {
  group('colour assignment order', () {
    test('dark canvas: sky blue, vermillion, green, purple, yellow', () {
      expect(
        <int>[for (var s = 0; s < 5; s++) traceArgb(s, dark: true)],
        <int>[0xFF56B4E9, 0xFFD55E00, 0xFF009E73, 0xFFCC79A7, 0xFFF0E442],
      );
    });

    test('light canvas: blue, vermillion, green, purple, sky blue', () {
      expect(
        <int>[for (var s = 0; s < 5; s++) traceArgb(s, dark: false)],
        <int>[0xFF0072B2, 0xFFD55E00, 0xFF009E73, 0xFFCC79A7, 0xFF56B4E9],
      );
    });

    test('more traces than colours cycle through the palette', () {
      for (final dark in <bool>[true, false]) {
        expect(traceArgb(5, dark: dark), traceArgb(0, dark: dark));
        expect(traceArgb(7, dark: dark), traceArgb(2, dark: dark));
        expect(traceArgb(10, dark: dark), traceArgb(0, dark: dark));
      }
    });

    test('a negative slot reads as slot 0', () {
      expect(traceArgb(-1, dark: true), 0xFF56B4E9);
    });

    test('no palette colour is the selection amber or black', () {
      for (final dark in <bool>[true, false]) {
        for (final argb in tracePalette(dark: dark)) {
          expect(argb, isNot(0xFFFFB627));
          expect(argb, isNot(0xFFE69F00));
          expect(argb & 0xFFFFFF, isNot(0));
        }
      }
    });

    test('the SVG export writes the same colours as #RRGGBB', () {
      expect(traceCssColor(0, dark: true), '#56B4E9');
      expect(traceCssColor(1, dark: true), '#D55E00');
      expect(traceCssColor(2, dark: false), '#009E73');
      expect(traceCssColor(0, dark: false), '#0072B2');
    });
  });

  group('traceRootLabel', () {
    const graph = SchematicGraph(
      moduleName: 'top',
      cells: <SchematicCell>[
        SchematicCell(
          id: r'$auto$1',
          label: 'u_alu',
          kind: CellKind.generic,
          type: 'alu',
          ports: <SchematicPort>[
            SchematicPort(
              id: r'$auto$1:Y',
              name: 'Y',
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
      ],
      edges: <SchematicEdge>[
        SchematicEdge(
          id: 'e1',
          sourcePortId: r'$auto$1:Y',
          targetPortId: 'port:q',
          netId: 4,
        ),
        SchematicEdge(
          id: 'e2',
          sourcePortId: 'port:clk',
          targetPortId: r'$auto$1:C',
          netId: 2,
        ),
      ],
    );
    const laidOut = LaidOutGraph(
      graph: graph,
      layout: NetlistLayout(
        bounds: BoundingBox(x: 0, y: 0, width: 1, height: 1),
        nodes: [],
        edges: <EdgeRoute>[],
      ),
    );

    test('a cell by its label, a pin as cell.pin, a port by its name', () {
      expect(
        traceRootLabel(const SelectedElementCell(cellId: r'$auto$1'), laidOut),
        'u_alu',
      );
      expect(
        traceRootLabel(
          const SelectedElementPort(
            cellId: r'$auto$1',
            portId: r'$auto$1:Y',
            portName: 'Y',
          ),
          laidOut,
        ),
        'u_alu.Y',
      );
      expect(
        traceRootLabel(
          const SelectedElementBoundaryPort(
            portId: 'port:clk',
            portName: 'clk',
          ),
          laidOut,
        ),
        'clk',
      );
    });

    test('a wire by the pin that drives it', () {
      expect(
        traceRootLabel(
          const SelectedElementWire(edgeId: 'e1', netId: 4),
          laidOut,
        ),
        'u_alu.Y',
      );
      expect(
        traceRootLabel(
          const SelectedElementWire(edgeId: 'e2', netId: 2),
          laidOut,
        ),
        'clk',
      );
    });

    test('an element the graph does not hold falls back to its id', () {
      expect(
        traceRootLabel(const SelectedElementCell(cellId: 'gone'), laidOut),
        'gone',
      );
      expect(
        traceRootLabel(
          const SelectedElementWire(edgeId: 'nope', netId: 9),
          laidOut,
        ),
        'nope',
      );
    });
  });

  test('TraceOverlay.ofLayers of no layers is the empty overlay', () {
    expect(TraceOverlay.ofLayers(const <TraceLayer>[]), TraceOverlay.empty);
  });
}
