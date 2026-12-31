// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The marks a Cone of Influence trace that follows the signal across module
// boundaries puts on the whole scope (netcrux#104), through the real render
// object: a ring in the cone accent around each submodule instance pin it
// passes through, and an outline around each module port through which it
// carries on in the parent. A trace that stays in the scope marks nothing.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/netcrux_colors.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart'
    show PortDirection;
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/schematic/symbol_shapes.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';

/// Scope mid: the instance u_leaf with pins i (west, centre (102, 22)) and
/// o (east, centre (178, 22)), and mid's own ports a and y.
const _laidOut = LaidOutGraph(
  graph: SchematicGraph(
    moduleName: 'mid',
    cells: <SchematicCell>[
      SchematicCell(
        id: 'u_leaf',
        kind: CellKind.generic,
        type: 'leaf',
        ports: <SchematicPort>[
          SchematicPort(
            id: 'u_leaf:i',
            name: 'i',
            direction: PortDirection.input,
            side: SchematicPortSide.west,
          ),
          SchematicPort(
            id: 'u_leaf:o',
            name: 'o',
            direction: PortDirection.output,
            side: SchematicPortSide.east,
          ),
        ],
      ),
    ],
    boundaryPorts: <SchematicBoundaryPort>[
      SchematicBoundaryPort(
        id: 'port:a',
        name: 'a',
        direction: PortDirection.input,
        width: 1,
      ),
      SchematicBoundaryPort(
        id: 'port:y',
        name: 'y',
        direction: PortDirection.output,
        width: 1,
      ),
    ],
    edges: <SchematicEdge>[],
  ),
  layout: NetlistLayout(
    nodes: <NodePosition>[
      NodePosition(
        id: 'u_leaf',
        bounds: BoundingBox(x: 100, y: 0, width: 80, height: 40),
        ports: <String, BoundingBox>{
          'u_leaf:i': BoundingBox(x: 0, y: 20, width: 4, height: 4),
          'u_leaf:o': BoundingBox(x: 76, y: 20, width: 4, height: 4),
        },
      ),
      NodePosition(
        id: 'port:a',
        bounds: BoundingBox(x: 10, y: 20, width: 10, height: 10),
      ),
      NodePosition(
        id: 'port:y',
        bounds: BoundingBox(x: 300, y: 20, width: 10, height: 10),
      ),
    ],
    edges: <EdgeRoute>[],
    bounds: BoundingBox(x: 0, y: 0, width: 400, height: 100),
  ),
);

TestRecordingCanvas _paint(TraceOverlay overlay) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: _laidOut,
    transform: ViewportTransform.identity,
    theme: ThemeData.light(),
    overlay: overlay,
    statsSink: const NoopRenderStatsSink(),
  )..layout(BoxConstraints.tight(const Size(400, 100)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  return context.canvas as TestRecordingCanvas;
}

bool _isMark(Paint paint) =>
    paint.style == PaintingStyle.stroke &&
    paint.color.toARGB32() == NetcruxColors.coneAccent.toARGB32() &&
    // Paint keeps its stroke width as a 32-bit float.
    (paint.strokeWidth - SchematicDetailMarks.leavingPinRingWidth).abs() < 1e-6;

/// The centres of the rings drawn around pins.
List<Offset> _rings(TestRecordingCanvas canvas) => <Offset>[
  for (final recorded in canvas.invocations)
    if (recorded.invocation.memberName == #drawCircle &&
        recorded.invocation.positionalArguments[1] ==
            SchematicDetailMarks.leavingPinRingRadius &&
        _isMark(recorded.invocation.positionalArguments[2] as Paint))
      recorded.invocation.positionalArguments[0] as Offset,
];

/// The outlines drawn around module ports.
List<Rect> _outlines(TestRecordingCanvas canvas) => <Rect>[
  for (final recorded in canvas.invocations)
    if (recorded.invocation.memberName == #drawRect &&
        _isMark(recorded.invocation.positionalArguments[1] as Paint))
      recorded.invocation.positionalArguments[0] as Rect,
];

void main() {
  test('rings the instance pins and outlines the ports the trace leaves '
      'through, and nothing else', () {
    // Fan-out of g_and in mid (crossing_cone_test): through u_leaf, in at i
    // and out at o, and up into top through port:y. port:a is not on it.
    final canvas = _paint(
      const TraceOverlay(
        mode: TraceOverlayMode.fanout,
        highlightedCellIds: <String>{'u_leaf'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{'port:y'},
        leavingPinIds: <String>{'u_leaf:i', 'u_leaf:o', 'port:y'},
      ),
    );
    expect(
      _rings(canvas),
      unorderedEquals(<Offset>[
        const Offset(102, 22),
        const Offset(178, 22),
      ]),
    );
    expect(_outlines(canvas), <Rect>[
      const Rect.fromLTWH(300, 20, 10, 10).inflate(
        SchematicDetailMarks.leavingPortOutset,
      ),
    ]);
  });

  test('a trace that stays in the scope marks no pin', () {
    final canvas = _paint(
      const TraceOverlay(
        mode: TraceOverlayMode.fanout,
        highlightedCellIds: <String>{'u_leaf'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{'port:y'},
      ),
    );
    expect(_rings(canvas), isEmpty);
    expect(_outlines(canvas), isEmpty);
  });

  test('the marks are part of the overlay: a change repaints', () {
    const plain = TraceOverlay(
      mode: TraceOverlayMode.fanin,
      highlightedCellIds: <String>{'u_leaf'},
      highlightedEdgeIds: <String>{},
      highlightedBoundaryPortIds: <String>{},
    );
    const marked = TraceOverlay(
      mode: TraceOverlayMode.fanin,
      highlightedCellIds: <String>{'u_leaf'},
      highlightedEdgeIds: <String>{},
      highlightedBoundaryPortIds: <String>{},
      leavingPinIds: <String>{'u_leaf:o'},
    );
    expect(marked == plain, isFalse);
    expect(marked.leavesAt('u_leaf:o'), isTrue);
    expect(plain.leavesAt('u_leaf:o'), isFalse);
    expect(
      marked,
      const TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: <String>{'u_leaf'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{},
        leavingPinIds: <String>{'u_leaf:o'},
      ),
    );
  });
}
