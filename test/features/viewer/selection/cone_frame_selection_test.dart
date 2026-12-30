// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Selecting inside a cone view that crossed module boundaries (netcrux#104):
// a click on a cell, wire or frame of another module carries the element's
// real scope and id (its origin), so a cross-probe, Copy Path and a link name
// its real hierarchical path. The drawing is the fan-in cone of top.g_out at
// depth 3 in the two-level fixture; the layout is hand-placed so each click
// lands where the test says.
//
// The expected paths are the fixture's hierarchy written out (`top.u_mid` is
// the instance u_mid of top; g_and is a cell of module mid), and the
// reference resolution is the selection made in its own scope with no
// origin, which is how 2.0 resolved every selection.

import 'dart:convert';
import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart' show ElementKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/element_path.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/features/viewer/selection/schematic_hit_test.dart';
import 'package:netcrux/services/remote/cxp/cxp_selection_resolver.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/cone_drawing.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';

const _top = HierarchyNode(path: <String>[], moduleName: 'top');
const _mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');

late NetlistModel _model;

LaidOutGraph _laidOut() {
  const builder = SchematicGraphBuilder();
  final graphs = ConeScopeGraphs(
    model: _model,
    scope: _top,
    scopeGraph: builder.build(_model, _top),
    build: (node) => builder.build(_model, node),
  );
  final cone = crossingConeMembership(
    graphs,
    const SelectedElement.cell(cellId: 'g_out'),
    mode: ConeOfInfluenceMode.fanin,
    depth: 3,
  );
  final drawing = coneDrawing(
    cone,
    graphs,
    moduleOf: (node) => schematicScopeModule(_model, node.resolve(_model)!),
  )!;
  // u_mid's frame spans (100,0) to (500,300), its pin y at (500,148) on the
  // east edge; mid's g_and at (150,100); top's g_out at (600,130). As in the
  // engine's layout (elk_cone_layout_golden_test), both wires on the pin end
  // at it: mid's @top.u_mid/e_5_0 runs along y = 250 inside the frame, then
  // up to the pin's centre (502,150); top's e_8_0 leaves the pin for g_out.
  return LaidOutGraph(
    graph: drawing.graph,
    layout: const NetlistLayout(
      nodes: <NodePosition>[
        NodePosition(
          id: 'u_mid',
          bounds: BoundingBox(x: 100, y: 0, width: 400, height: 300),
          ports: <String, BoundingBox>{
            'u_mid:y': BoundingBox(x: 400, y: 148, width: 4, height: 4),
          },
        ),
        NodePosition(
          id: 'top.u_mid.g_and',
          bounds: BoundingBox(x: 150, y: 100, width: 80, height: 42),
        ),
        NodePosition(
          id: 'g_out',
          bounds: BoundingBox(x: 600, y: 130, width: 80, height: 32),
        ),
      ],
      edges: <EdgeRoute>[
        EdgeRoute(
          id: '@top.u_mid/e_5_0',
          points: <LayoutPoint>[
            LayoutPoint(300, 250),
            LayoutPoint(470, 250),
            LayoutPoint(470, 150),
            LayoutPoint(502, 150),
          ],
        ),
        EdgeRoute(
          id: 'e_8_0',
          points: <LayoutPoint>[LayoutPoint(502, 150), LayoutPoint(600, 150)],
        ),
      ],
      bounds: BoundingBox(x: 0, y: 0, width: 700, height: 300),
    ),
    cone: ConeViewExtent(
      request: const ConeViewRequest(
        scope: _top,
        root: SelectedElement.cell(cellId: 'g_out'),
        depth: 3,
      ),
      scopeCellCount: 3,
      frames: drawing.frames,
      origins: drawing.origins,
    ),
  );
}

SelectedElement _hit(LaidOutGraph laidOut, double x, double y) =>
    SchematicHitTester(
      laidOut: laidOut,
      transform: ViewportTransform.identity,
    ).hitTest(Offset(x, y));

void main() {
  setUpAll(() {
    _model = NetlistModel.fromJson(
      jsonDecode(
            File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
          )
          as Map<String, Object?>,
    );
  });

  group('hit-testing carries the real scope', () {
    test('a cell of another module', () {
      final hit = _hit(_laidOut(), 190, 120);
      expect(
        hit,
        const SelectedElement.cell(
          cellId: 'top.u_mid.g_and',
          origin: ElementOrigin(scope: _mid, localId: 'g_and'),
        ),
      );
      expect(hit.local, const SelectedElement.cell(cellId: 'g_and'));
    });

    test("a cell of the cone's own scope has no origin", () {
      expect(
        _hit(_laidOut(), 640, 140),
        const SelectedElement.cell(cellId: 'g_out'),
      );
    });

    test('a wire of another module, with its own net id', () {
      final hit = _hit(_laidOut(), 400, 251);
      expect(hit, isA<SelectedElementWire>());
      final wire = hit as SelectedElementWire;
      expect(wire.edgeId, '@top.u_mid/e_5_0');
      expect(wire.netId, isNegative);
      expect(
        wire.origin,
        const ElementOrigin(scope: _mid, localId: 'e_5_0', localNetId: 5),
      );
    });

    test('a frame pin is the instance pin, the title band the instance', () {
      // Both wires on the pin end inside its box, so the pin must be tested
      // before the wires, as a cell's pins are.
      const pin = SelectedElement.port(
        cellId: 'u_mid',
        portId: 'u_mid:y',
        portName: 'y',
      );
      for (final (x, y) in <(double, double)>[
        (502, 150),
        (499, 149),
        (505, 151),
      ]) {
        expect(_hit(_laidOut(), x, y), pin, reason: 'click at ($x, $y)');
      }
      // Off the pin, the wires are still theirs.
      expect(_hit(_laidOut(), 560, 151), isA<SelectedElementWire>());
      expect(_hit(_laidOut(), 470, 200), isA<SelectedElementWire>());
      expect(
        _hit(_laidOut(), 300, 10),
        const SelectedElement.cell(cellId: 'u_mid'),
      );
      // Inside the frame, below the title band, on nothing: no selection.
      expect(_hit(_laidOut(), 300, 200), const SelectedElement.none());
    });
  });

  group('a selection with an origin names its real path', () {
    test('cross-probe of a cell of another module', () {
      final hit = _hit(_laidOut(), 190, 120);
      final resolved = resolveCxpSelection(
        element: hit,
        model: _model,
        scope: _top,
      )!;
      expect(resolved.element.kind, ElementKind.instance);
      expect(resolved.element.path, 'top.u_mid.g_and');
      expect(resolved.scopePath, 'top.u_mid');
      // Without its origin the drawn id would be read in the scope on show.
      final lost = resolveCxpSelection(
        element: const SelectedElement.cell(cellId: 'top.u_mid.g_and'),
        model: _model,
        scope: _top,
      )!;
      expect(lost.element.path, 'top.top.u_mid.g_and');
    });

    test('cross-probe of a wire of another module names its net there', () {
      final hit = _hit(_laidOut(), 400, 251);
      final resolved = resolveCxpSelection(
        element: hit,
        model: _model,
        scope: _top,
      )!;
      // mid's net 5 is `y`; top's net 5 is `z`.
      expect(resolved.element.path, 'top.u_mid.y');
      expect(
        resolved.element,
        resolveCxpSelection(
          element: const SelectedElement.wire(edgeId: 'e_5_0', netId: 5),
          model: _model,
          scope: _mid,
        )!.element,
      );
    });

    test('Copy Path of a cell of another module', () {
      final hit = _hit(_laidOut(), 190, 120);
      expect(
        buildElementPath(topModuleName: 'top', scope: _top, element: hit),
        'top.u_mid.g_and:cell',
      );
    });

    test('a pin keeps its origin and resolves as the pin in its scope', () {
      const origin = ElementOrigin(scope: _mid, localId: 'g_and');
      const pin = SelectedElement.port(
        cellId: 'top.u_mid.g_and',
        portId: 'top.u_mid.g_and:Y',
        portName: 'Y',
        origin: origin,
      );
      expect(
        pin.local,
        const SelectedElement.port(
          cellId: 'g_and',
          portId: 'g_and:Y',
          portName: 'Y',
        ),
      );
      expect(
        buildElementPath(topModuleName: 'top', scope: _top, element: pin),
        'top.u_mid.g_and.Y',
      );
      expect(pin.dropOrigin, isNot(pin));
      expect(pin.dropOrigin.origin, isNull);
    });
  });
}
