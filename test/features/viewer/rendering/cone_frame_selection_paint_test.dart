// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// What the painter lights for a selection in a cone view that crossed module
// boundaries (netcrux#104), through the real render object:
//
// * a wire of another module (`@<path>/<wire>`, its net a negative id the
//   drawing gave that module's net, with its origin) lights every drawn wire
//   of that net, as a wire selection does in one scope, and never a wire of
//   another net that shares the real net number in the cone's own scope;
// * when the cone climbed above its own scope, a port of that scope selected
//   in it (`port:a`, no origin: the cone's root) lights the pin on its frame,
//   the only place the port is drawn.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/netcrux_colors.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/selection/selection.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';

const _top = HierarchyNode(path: <String>[], moduleName: 'top');
const _mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');

/// Three wires of mid's net 5 drawn as net -1, one of mid's net 6 drawn as
/// -2, and top's own net 5. The wires lie on separate rows.
const _wires = <(String, int)>[
  ('@top.u_mid/e_5_0', -1),
  ('@top.u_mid/e_5_1', -1),
  ('@top.u_mid/e_5_2', -1),
  ('@top.u_mid/e_6_0', -2),
  ('e_5_0', 5),
];

LaidOutGraph _laidOut({
  required HierarchyNode scope,
  List<ConeFrame> frames = const <ConeFrame>[],
  // A layout with no node paints nothing; the frame's node stands in.
  List<NodePosition> nodes = const <NodePosition>[
    NodePosition(
      id: 'u_mid',
      bounds: BoundingBox(x: 100, y: 0, width: 200, height: 100),
    ),
  ],
}) => LaidOutGraph(
  graph: SchematicGraph(
    moduleName: scope.moduleName,
    cells: const <SchematicCell>[],
    boundaryPorts: const <SchematicBoundaryPort>[],
    edges: <SchematicEdge>[
      for (final (id, net) in _wires)
        SchematicEdge(
          id: id,
          sourcePortId: 'src:$id',
          targetPortId: 'dst:$id',
          netId: net,
        ),
    ],
  ),
  layout: NetlistLayout(
    nodes: nodes,
    edges: <EdgeRoute>[
      for (final (i, (id, _)) in _wires.indexed)
        EdgeRoute(
          id: id,
          points: <LayoutPoint>[
            LayoutPoint(20, 150.0 + 10 * i),
            LayoutPoint(300, 150.0 + 10 * i),
          ],
        ),
    ],
    bounds: const BoundingBox(x: 0, y: 0, width: 400, height: 220),
  ),
  cone: ConeViewExtent(
    request: ConeViewRequest(
      scope: scope,
      root: const SelectedElement.boundaryPort(portId: 'port:a', portName: 'a'),
    ),
    scopeCellCount: 1,
    frames: frames,
  ),
);

TestRecordingCanvas _paint(LaidOutGraph laidOut, Selection selection) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: laidOut,
    transform: ViewportTransform.identity,
    theme: ThemeData.light(),
    selection: selection,
    statsSink: const NoopRenderStatsSink(),
  )..layout(BoxConstraints.tight(const Size(400, 220)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  return context.canvas as TestRecordingCanvas;
}

/// How many wires were stroked with the selected-wire core colour.
int _litWires(TestRecordingCanvas canvas) {
  final core = NetcruxColors.selectedWireCore.toARGB32();
  var count = 0;
  for (final recorded in canvas.invocations) {
    final invocation = recorded.invocation;
    if (invocation.memberName != #drawPath) continue;
    final paint = invocation.positionalArguments[1] as Paint;
    if (paint.color.toARGB32() == core) count++;
  }
  return count;
}

/// The rects filled with the selection accent.
List<Rect> _accentRects(TestRecordingCanvas canvas) {
  final accent = NetcruxColors.selectionAccent.toARGB32();
  return <Rect>[
    for (final recorded in canvas.invocations)
      if (recorded.invocation.memberName == #drawRect &&
          (recorded.invocation.positionalArguments[1] as Paint).style ==
              PaintingStyle.fill &&
          (recorded.invocation.positionalArguments[1] as Paint).color
                  .toARGB32() ==
              accent)
        recorded.invocation.positionalArguments[0] as Rect,
  ];
}

void main() {
  group('a wire of another module', () {
    test('lights every drawn wire of its net there, and nothing else', () {
      final canvas = _paint(
        _laidOut(scope: _top),
        Selection.single(
          const SelectedElement.wire(
            edgeId: '@top.u_mid/e_5_1',
            netId: -1,
            origin: ElementOrigin(
              scope: _mid,
              localId: 'e_5_1',
              localNetId: 5,
            ),
          ),
        ),
      );
      // mid's three wires of net 5; not mid's net 6, not top's net 5.
      expect(_litWires(canvas), 3);
    });

    test('a negative net id with no origin still lights only its own wire', () {
      // An unresolved hit carries -1 as a sentinel; it must never match the
      // drawn net -1 of another module.
      final canvas = _paint(
        _laidOut(scope: _top),
        Selection.single(
          const SelectedElement.wire(edgeId: 'e_5_0', netId: -1),
        ),
      );
      expect(_litWires(canvas), 1);
    });
  });

  group('a cone that climbed above its own scope', () {
    // The cone of mid's port:a drawn with mid as the frame `top.u_mid` in
    // top; the frame's pin a sits at (100, 40) to (104, 44).
    const pinA = 'top.u_mid:a';
    final climbed = _laidOut(
      scope: _mid,
      frames: const <ConeFrame>[
        ConeFrame(
          id: 'top.u_mid',
          instanceName: 'u_mid',
          moduleName: 'mid',
          scope: _mid,
          pins: <SchematicPort>[
            SchematicPort(
              id: pinA,
              name: 'a',
              direction: PortDirection.input,
              side: SchematicPortSide.west,
            ),
          ],
        ),
      ],
      nodes: const <NodePosition>[
        NodePosition(
          id: 'top.u_mid',
          bounds: BoundingBox(x: 100, y: 0, width: 200, height: 100),
          ports: <String, BoundingBox>{
            pinA: BoundingBox(x: 0, y: 40, width: 4, height: 4),
          },
        ),
      ],
    );
    const pinRect = Rect.fromLTWH(100, 40, 4, 4);

    test("the own scope's port lights the pin on its frame", () {
      final canvas = _paint(
        climbed,
        Selection.single(
          const SelectedElement.boundaryPort(portId: 'port:a', portName: 'a'),
        ),
      );
      expect(_accentRects(canvas), <Rect>[pinRect]);
    });

    test('so does the pin itself, selected on the canvas', () {
      final canvas = _paint(
        climbed,
        Selection.single(
          const SelectedElement.port(
            cellId: 'top.u_mid',
            portId: pinA,
            portName: 'a',
            origin: ElementOrigin(scope: _top, localId: 'u_mid'),
          ),
        ),
      );
      expect(_accentRects(canvas), <Rect>[pinRect]);
    });

    test('a port of another name, or of the module above, does not', () {
      for (final element in const <SelectedElement>[
        SelectedElement.boundaryPort(portId: 'port:b', portName: 'b'),
        SelectedElement.boundaryPort(
          portId: 'port:@top/a',
          portName: 'a',
          origin: ElementOrigin(scope: _top, localId: 'port:a'),
        ),
      ]) {
        final canvas = _paint(climbed, Selection.single(element));
        expect(_accentRects(canvas), isEmpty, reason: '$element');
      }
    });
  });
}
