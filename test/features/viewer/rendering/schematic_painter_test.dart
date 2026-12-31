// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show Paragraph;

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/activity/activity_color_scheme.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/features/viewer/providers/pane_render_stats.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/services/schematic/schematic_crossing_overlay_provider.dart';

LaidOutGraph _twoCellGraph() {
  const portA = SchematicPort(
    id: 'u_and:A',
    name: 'A',
    direction: PortDirection.input,
    side: SchematicPortSide.west,
  );
  const portB = SchematicPort(
    id: 'u_and:B',
    name: 'B',
    direction: PortDirection.input,
    side: SchematicPortSide.west,
  );
  const portY = SchematicPort(
    id: 'u_and:Y',
    name: 'Y',
    direction: PortDirection.output,
    side: SchematicPortSide.east,
  );
  const cell = SchematicCell(
    id: 'u_and',
    kind: CellKind.andGate,
    type: r'$and',
    ports: <SchematicPort>[portA, portB, portY],
  );
  const boundary = SchematicBoundaryPort(
    id: 'port:y',
    name: 'y',
    direction: PortDirection.output,
    width: 1,
  );
  const graph = SchematicGraph(
    moduleName: 'and2',
    cells: <SchematicCell>[cell],
    boundaryPorts: <SchematicBoundaryPort>[boundary],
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
          'u_and:A': BoundingBox(x: 0, y: 10, width: 4, height: 4),
          'u_and:B': BoundingBox(x: 0, y: 40, width: 4, height: 4),
          'u_and:Y': BoundingBox(x: 76, y: 28, width: 4, height: 4),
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
        points: <LayoutPoint>[
          LayoutPoint(100, 60),
          LayoutPoint(130, 60),
          LayoutPoint(130, 38),
          LayoutPoint(160, 38),
        ],
      ),
    ],
    bounds: BoundingBox(x: 0, y: 0, width: 200, height: 100),
  );
  return const LaidOutGraph(graph: graph, layout: layout);
}

/// Builds a graph of [cellCount] cells laid out in a single row, so a
/// paint pass has a design of a controllable size to walk.
LaidOutGraph _rowGraph(int cellCount) {
  final cells = <SchematicCell>[
    for (var i = 0; i < cellCount; i++)
      SchematicCell(
        id: 'c$i',
        kind: CellKind.andGate,
        type: r'$and',
        ports: const <SchematicPort>[],
      ),
  ];
  final nodes = <NodePosition>[
    for (var i = 0; i < cellCount; i++)
      NodePosition(
        id: 'c$i',
        bounds: BoundingBox(x: i * 10.0, y: 0, width: 8, height: 8),
      ),
  ];
  return LaidOutGraph(
    graph: SchematicGraph(
      moduleName: 'row',
      cells: cells,
      boundaryPorts: const <SchematicBoundaryPort>[],
      edges: const <SchematicEdge>[],
    ),
    layout: NetlistLayout(
      nodes: nodes,
      edges: const <EdgeRoute>[],
      bounds: BoundingBox(x: 0, y: 0, width: cellCount * 10.0, height: 8),
    ),
  );
}

/// What the cell pass issued when [graph] is painted at [zoom]: how many
/// batched fills (`drawVertices`, the overview band's one call for every
/// cell on screen) and how many per-cell rectangles anchored at a translated
/// origin (the other bands' body painters; the one other origin-anchored
/// rect is the viewport background fill).
({int batchedFills, int perCellRects}) _cellPassOps(
  LaidOutGraph graph,
  double zoom,
) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: graph,
    transform: ViewportTransform(zoom: zoom, offset: Offset.zero),
    theme: ThemeData.light(),
    statsSink: const NoopRenderStatsSink(),
  )..layout(BoxConstraints.tight(const Size(1400, 900)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  var batchedFills = 0;
  var perCellRects = 0;
  for (final recorded in (context.canvas as TestRecordingCanvas).invocations) {
    final call = recorded.invocation;
    if (call.memberName == #drawVertices) batchedFills++;
    if (call.memberName == #drawRect &&
        call.positionalArguments.first is Rect &&
        (call.positionalArguments.first as Rect).topLeft == Offset.zero &&
        (call.positionalArguments.first as Rect).size !=
            const Size(1400, 900)) {
      perCellRects++;
    }
  }
  return (batchedFills: batchedFills, perCellRects: perCellRects);
}

/// Paints [graph] with [overlay] active and returns how many canvas
/// operations the pass issued.
int _paintOpCount(LaidOutGraph graph, SchematicCrossingOverlay? overlay) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: graph,
    transform: ViewportTransform.identity,
    theme: ThemeData.light(),
    statsSink: const NoopRenderStatsSink(),
    crossingOverlay: overlay,
  )..layout(BoxConstraints.tight(const Size(4000, 400)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  return (context.canvas as TestRecordingCanvas).invocations.length;
}

void main() {
  group('overview band cell pass', () {
    test('fills every cell on screen with one batched call at a far-out '
        'zoom, and none per cell', () {
      // At 0.002 the helper's 8 px cells would be 0.016 device pixels; the
      // batch grows each to the device-pixel floor
      // (`overview_batch_test.dart` holds the floor arithmetic).
      final ops = _cellPassOps(_rowGraph(3), 0.002);
      expect(ops.batchedFills, 1);
      expect(ops.perCellRects, 0);
    });

    test('the mid band paints cells one at a time, with no batch', () {
      // At 0.5 and 0.3 (mid band) the same cells are symbol bodies.
      expect(_cellPassOps(_rowGraph(3), 0.5).batchedFills, 0);
      expect(_cellPassOps(_rowGraph(3), 0.3).batchedFills, 0);
    });

    test('the overview floor in design units is the pixel floor over the '
        'zoom', () {
      const zoom = 0.002;
      expect(
        SchematicViewportLimits.overviewMinCellPx / zoom,
        closeTo(1000, 1e-9),
      );
    });
  });

  group('ViewportTransform', () {
    test('identity has zoom 1 and zero offset', () {
      expect(ViewportTransform.identity.zoom, 1.0);
      expect(ViewportTransform.identity.offset, Offset.zero);
    });

    test('equality compares zoom and offset', () {
      const a = ViewportTransform(zoom: 2, offset: Offset(10, 20));
      const b = ViewportTransform(zoom: 2, offset: Offset(10, 20));
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  group('SchematicViewportLimits', () {
    test('clamps below the floor and above the ceiling', () {
      expect(SchematicViewportLimits.clampZoom(0.0001), 0.001);
      expect(SchematicViewportLimits.clampZoom(1), 1.0);
      expect(SchematicViewportLimits.clampZoom(50), 10);
    });
  });

  group('NoopRenderStatsSink', () {
    test('record() is a no-op (no throw, no side-effects)', () {
      const NoopRenderStatsSink().record(PaneRenderStats.empty);
    });
  });

  group('RecordingRenderStatsSink', () {
    test('captures every sample in order', () {
      final sink = RecordingRenderStatsSink()
        ..record(
          const PaneRenderStats(
            frameNumber: 1,
            paintMicroseconds: 10,
            visibleCells: 1,
            visibleEdges: 1,
            totalCells: 1,
            totalEdges: 1,
          ),
        )
        ..record(
          const PaneRenderStats(
            frameNumber: 2,
            paintMicroseconds: 20,
            visibleCells: 2,
            visibleEdges: 2,
            totalCells: 2,
            totalEdges: 2,
          ),
        );
      expect(sink.samples, hasLength(2));
      expect(sink.last!.frameNumber, 2);
    });

    test('last is null before any record() call', () {
      final sink = RecordingRenderStatsSink();
      expect(sink.last, isNull);
    });
  });

  group('crossing overlay paint cost', () {
    const overlay = SchematicCrossingOverlay(
      sourceCellIds: <String>{'c1'},
      destinationCellIds: <String>{'c2'},
      intermediateCellIds: <String>{},
      severityColor: Color(0xFFFF0000),
    );

    test('costs one op per overlay cell, independent of design size', () {
      // The overlay pass must iterate its own id sets, not scan every
      // cell in the design. If it ever regresses to a full scan this
      // delta stays 2 but the base cost explodes, so assert both the
      // delta and that it does not grow with the design.
      final smallDelta =
          _paintOpCount(_rowGraph(50), overlay) -
          _paintOpCount(_rowGraph(50), null);
      final largeDelta =
          _paintOpCount(_rowGraph(400), overlay) -
          _paintOpCount(_rowGraph(400), null);
      expect(smallDelta, 2, reason: 'one stroked rect per named cell');
      expect(largeDelta, smallDelta);
    });

    test('a cell in two roles is stroked exactly once', () {
      const doubled = SchematicCrossingOverlay(
        sourceCellIds: <String>{'c1'},
        destinationCellIds: <String>{'c1'},
        intermediateCellIds: <String>{'c1'},
        severityColor: Color(0xFFFF0000),
      );
      final delta =
          _paintOpCount(_rowGraph(50), doubled) -
          _paintOpCount(_rowGraph(50), null);
      expect(delta, 1);
    });

    test('ids absent from the layout draw nothing', () {
      const absent = SchematicCrossingOverlay(
        sourceCellIds: <String>{'not_a_cell'},
        destinationCellIds: <String>{},
        intermediateCellIds: <String>{},
        severityColor: Color(0xFFFF0000),
      );
      final delta =
          _paintOpCount(_rowGraph(50), absent) -
          _paintOpCount(_rowGraph(50), null);
      expect(delta, 0);
    });
  });

  group('crossing overlay wires', () {
    // Net 4 is a two-strand net (two laid-out edges); net 5 is unrelated.
    LaidOutGraph wiredGraph() {
      EdgeRoute route(String id, double y) => EdgeRoute(
        id: id,
        points: <LayoutPoint>[LayoutPoint(10, y), LayoutPoint(90, y)],
      );
      return LaidOutGraph(
        graph: const SchematicGraph(
          moduleName: 'wired',
          cells: <SchematicCell>[
            SchematicCell(
              id: 'c0',
              kind: CellKind.andGate,
              type: r'$and',
              ports: <SchematicPort>[],
            ),
          ],
          boundaryPorts: <SchematicBoundaryPort>[],
          edges: <SchematicEdge>[],
        ),
        layout: NetlistLayout(
          nodes: const <NodePosition>[
            NodePosition(
              id: 'c0',
              bounds: BoundingBox(x: 0, y: 0, width: 8, height: 8),
            ),
          ],
          edges: <EdgeRoute>[
            route('e_4_0', 20),
            route('e_4_1', 30),
            route('e_5_0', 40),
          ],
          bounds: const BoundingBox(x: 0, y: 0, width: 100, height: 50),
        ),
      );
    }

    const severity = Color(0xFFD32F2F);

    List<Paint> pathPaints(SchematicCrossingOverlay? overlay) {
      final renderObject = SchematicCanvasRenderObject(
        laidOut: wiredGraph(),
        transform: ViewportTransform.identity,
        theme: ThemeData.light(),
        statsSink: const NoopRenderStatsSink(),
        crossingOverlay: overlay,
      )..layout(BoxConstraints.tight(const Size(400, 200)));
      final context = TestRecordingPaintingContext(TestRecordingCanvas());
      renderObject.paint(context, Offset.zero);
      return <Paint>[
        for (final recorded
            in (context.canvas as TestRecordingCanvas).invocations)
          if (recorded.invocation.memberName == #drawPath)
            recorded.invocation.positionalArguments[1] as Paint,
      ];
    }

    test('a net-only overlay is not empty', () {
      const overlay = SchematicCrossingOverlay(
        sourceCellIds: <String>{},
        destinationCellIds: <String>{},
        intermediateCellIds: <String>{},
        severityColor: severity,
        netIds: <int>{4},
      );
      expect(overlay.isEmpty, isFalse);
      expect(overlay == SchematicCrossingOverlay.empty, isFalse);
    });

    test('every strand of the crossing net paints in the severity colour', () {
      const overlay = SchematicCrossingOverlay(
        sourceCellIds: <String>{},
        destinationCellIds: <String>{},
        intermediateCellIds: <String>{},
        severityColor: severity,
        netIds: <int>{4},
      );
      final withOverlay = pathPaints(
        overlay,
      ).where((p) => p.color.toARGB32() == severity.toARGB32()).length;
      final without = pathPaints(
        null,
      ).where((p) => p.color.toARGB32() == severity.toARGB32()).length;
      expect(without, 0);
      expect(withOverlay, 2, reason: 'both net-4 strands, not net 5');
    });

    test('an overlay without net ids paints no wires', () {
      const overlay = SchematicCrossingOverlay(
        sourceCellIds: <String>{'c0'},
        destinationCellIds: <String>{},
        intermediateCellIds: <String>{},
        severityColor: severity,
      );
      expect(pathPaints(overlay).length, pathPaints(null).length);
    });
  });

  group('activity coloring wires', () {
    LaidOutGraph wiredGraph() {
      EdgeRoute route(String id, double y) => EdgeRoute(
        id: id,
        points: <LayoutPoint>[LayoutPoint(10, y), LayoutPoint(90, y)],
      );
      return LaidOutGraph(
        graph: const SchematicGraph(
          moduleName: 'wired',
          cells: <SchematicCell>[
            SchematicCell(
              id: 'c0',
              kind: CellKind.andGate,
              type: r'$and',
              ports: <SchematicPort>[],
            ),
          ],
          boundaryPorts: <SchematicBoundaryPort>[],
          edges: <SchematicEdge>[],
        ),
        layout: NetlistLayout(
          nodes: const <NodePosition>[
            NodePosition(
              id: 'c0',
              bounds: BoundingBox(x: 0, y: 0, width: 8, height: 8),
            ),
          ],
          edges: <EdgeRoute>[route('e_hot', 20), route('e_none', 30)],
          bounds: const BoundingBox(x: 0, y: 0, width: 100, height: 50),
        ),
      );
    }

    final theme = ThemeData.dark();

    List<Paint> pathPaints(Map<String, Color>? override) {
      final renderObject = SchematicCanvasRenderObject(
        laidOut: wiredGraph(),
        transform: ViewportTransform.identity,
        theme: theme,
        statsSink: const NoopRenderStatsSink(),
        netActivityColorOverride: override,
      )..layout(BoxConstraints.tight(const Size(400, 200)));
      final context = TestRecordingPaintingContext(TestRecordingCanvas());
      renderObject.paint(context, Offset.zero);
      return <Paint>[
        for (final recorded
            in (context.canvas as TestRecordingCanvas).invocations)
          if (recorded.invocation.memberName == #drawPath)
            recorded.invocation.positionalArguments[1] as Paint,
      ];
    }

    test('a colored wire paints its color, wider than an uncolored one', () {
      const hot = Color(0xFFE74C3C);
      final paints = pathPaints(const <String, Color>{'e_hot': hot});
      final colored = paints.singleWhere(
        (p) => p.color.toARGB32() == hot.toARGB32(),
      );
      final others = paints.where((p) => !identical(p, colored));
      expect(others, isNotEmpty);
      for (final p in others) {
        expect(colored.strokeWidth, greaterThan(p.strokeWidth));
      }
    });

    test('a wire with no activity color fades while the coloring is '
        'shown', () {
      final wire = theme.colorScheme.onSurfaceVariant;
      final shown = pathPaints(const <String, Color>{
        'e_hot': Color(0xFFE74C3C),
      });
      expect(
        shown.map((p) => p.color.toARGB32()),
        contains(ActivityColorScheme.uncoloredWire(wire).toARGB32()),
      );
      final hidden = pathPaints(null).map((p) => p.color.toARGB32());
      expect(hidden, contains(wire.toARGB32()));
      expect(
        hidden,
        isNot(contains(ActivityColorScheme.uncoloredWire(wire).toARGB32())),
      );
    });
  });

  group('boundary port labels', () {
    test('an input is named on its west side and an output on its east, '
        'clear of the wire each one carries', () {
      // An input's wire leaves the east face of its box, an output's wire
      // arrives at the west face. A name drawn on the wire side lies over
      // the wire, which is how a register file read `rd_addr` and `clk`.
      const input = SchematicBoundaryPort(
        id: 'port:rd_addr',
        name: 'rd_addr',
        direction: PortDirection.input,
        width: 5,
      );
      const output = SchematicBoundaryPort(
        id: 'port:rs1',
        name: 'rs1',
        direction: PortDirection.output,
        width: 32,
      );
      const inputBox = BoundingBox(x: 200, y: 40, width: 16, height: 16);
      const outputBox = BoundingBox(x: 400, y: 40, width: 16, height: 16);
      const laidOut = LaidOutGraph(
        graph: SchematicGraph(
          moduleName: 'rf',
          cells: <SchematicCell>[],
          boundaryPorts: <SchematicBoundaryPort>[input, output],
          edges: <SchematicEdge>[],
        ),
        layout: NetlistLayout(
          nodes: <NodePosition>[
            NodePosition(id: 'port:rd_addr', bounds: inputBox),
            NodePosition(id: 'port:rs1', bounds: outputBox),
          ],
          edges: <EdgeRoute>[],
          bounds: BoundingBox(x: 0, y: 0, width: 600, height: 100),
        ),
      );
      final renderObject = SchematicCanvasRenderObject(
        laidOut: laidOut,
        transform: ViewportTransform.identity,
        theme: ThemeData.light(),
        statsSink: const NoopRenderStatsSink(),
      )..layout(BoxConstraints.tight(const Size(800, 200)));
      final context = TestRecordingPaintingContext(TestRecordingCanvas());
      renderObject.paint(context, Offset.zero);
      final labels = <({double left, double right})>[
        for (final recorded
            in (context.canvas as TestRecordingCanvas).invocations)
          if (recorded.invocation.memberName == #drawParagraph)
            () {
              final args = recorded.invocation.positionalArguments;
              final left = (args[1] as Offset).dx;
              return (
                left: left,
                right: left + (args[0] as Paragraph).longestLine,
              );
            }(),
      ]..sort((a, b) => a.left.compareTo(b.left));
      expect(labels, hasLength(2));
      expect(labels.first.right, lessThanOrEqualTo(inputBox.x));
      expect(labels.last.left, greaterThanOrEqualTo(outputBox.x + 16));
    });

    test('an inout that drives its net is named on its west side, one that '
        'another driver drives on its east', () {
      // A supply port nothing else drives is the source of its wires, which
      // leave the east face of its box, as an input's do.
      const vdd = SchematicBoundaryPort(
        id: 'port:vdd',
        name: 'vdd',
        direction: PortDirection.inout,
        width: 1,
      );
      const pad = SchematicBoundaryPort(
        id: 'port:pad',
        name: 'pad',
        direction: PortDirection.inout,
        width: 1,
      );
      const vddBox = BoundingBox(x: 200, y: 40, width: 16, height: 16);
      const padBox = BoundingBox(x: 400, y: 40, width: 16, height: 16);
      const laidOut = LaidOutGraph(
        graph: SchematicGraph(
          moduleName: 'top',
          cells: <SchematicCell>[],
          boundaryPorts: <SchematicBoundaryPort>[vdd, pad],
          edges: <SchematicEdge>[
            SchematicEdge(
              id: 'e0',
              sourcePortId: 'port:vdd',
              targetPortId: 'u0:VPWR',
              netId: 2,
            ),
            SchematicEdge(
              id: 'e1',
              sourcePortId: 'u0:Y',
              targetPortId: 'port:pad',
              netId: 3,
            ),
          ],
        ),
        layout: NetlistLayout(
          nodes: <NodePosition>[
            NodePosition(id: 'port:vdd', bounds: vddBox),
            NodePosition(id: 'port:pad', bounds: padBox),
          ],
          edges: <EdgeRoute>[],
          bounds: BoundingBox(x: 0, y: 0, width: 600, height: 100),
        ),
      );
      final renderObject = SchematicCanvasRenderObject(
        laidOut: laidOut,
        transform: ViewportTransform.identity,
        theme: ThemeData.light(),
        statsSink: const NoopRenderStatsSink(),
      )..layout(BoxConstraints.tight(const Size(800, 200)));
      final context = TestRecordingPaintingContext(TestRecordingCanvas());
      renderObject.paint(context, Offset.zero);
      final labels = <({double left, double right})>[
        for (final recorded
            in (context.canvas as TestRecordingCanvas).invocations)
          if (recorded.invocation.memberName == #drawParagraph)
            () {
              final args = recorded.invocation.positionalArguments;
              final left = (args[1] as Offset).dx;
              return (
                left: left,
                right: left + (args[0] as Paragraph).longestLine,
              );
            }(),
      ]..sort((a, b) => a.left.compareTo(b.left));
      expect(labels, hasLength(2));
      expect(labels.first.right, lessThanOrEqualTo(vddBox.x));
      expect(labels.last.left, greaterThanOrEqualTo(padBox.x + 16));
    });
  });

  group('SchematicCanvas widget', () {
    testWidgets('paints an empty graph without exception', (tester) async {
      final sink = RecordingRenderStatsSink();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: SchematicCanvas(
                laidOut: LaidOutGraph.empty,
                transform: ViewportTransform.identity,
                statsSink: sink,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(sink.last, isNotNull);
      // Empty graph → zero painted cells / edges.
      expect(sink.last!.visibleCells, 0);
      expect(sink.last!.visibleEdges, 0);
    });

    testWidgets('paints a populated graph and records cell/edge counts', (
      tester,
    ) async {
      final sink = RecordingRenderStatsSink();
      final graph = _twoCellGraph();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: SchematicCanvas(
                laidOut: graph,
                transform: ViewportTransform.identity,
                statsSink: sink,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(sink.last, isNotNull);
      expect(sink.last!.visibleCells, 1);
      expect(sink.last!.visibleEdges, 1);
      expect(sink.last!.totalCells, 1);
      expect(sink.last!.totalEdges, 1);
    });

    testWidgets('culls cells/edges panned entirely off-screen', (
      tester,
    ) async {
      final sink = RecordingRenderStatsSink();
      final graph = _twoCellGraph();
      // Pan the design far to the left of the viewport so no element
      // overlaps the visible design rect (even with the cull margin).
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: SchematicCanvas(
                laidOut: graph,
                transform: const ViewportTransform(
                  zoom: 1,
                  offset: Offset(-100000, 0),
                ),
                statsSink: sink,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Nothing on-screen → nothing drawn, but the graph still has its
      // one cell / one edge.
      expect(sink.last!.visibleCells, 0);
      expect(sink.last!.visibleEdges, 0);
      expect(sink.last!.totalCells, 1);
      expect(sink.last!.totalEdges, 1);
    });

    testWidgets('cullingEnabled: false paints off-screen elements', (
      tester,
    ) async {
      final sink = RecordingRenderStatsSink();
      final graph = _twoCellGraph();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: SchematicCanvas(
                laidOut: graph,
                transform: const ViewportTransform(
                  zoom: 1,
                  offset: Offset(-100000, 0),
                ),
                statsSink: sink,
                cullingEnabled: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Same off-screen pan, but culling disabled → every element draws.
      expect(sink.last!.visibleCells, 1);
      expect(sink.last!.visibleEdges, 1);
    });

    testWidgets('changing transform repaints', (tester) async {
      final sink = RecordingRenderStatsSink();
      final graph = _twoCellGraph();
      Widget host(ViewportTransform transform) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: SchematicCanvas(
              laidOut: graph,
              transform: transform,
              statsSink: sink,
            ),
          ),
        ),
      );
      await tester.pumpWidget(host(ViewportTransform.identity));
      await tester.pumpAndSettle();
      final framesAfterInitial = sink.samples.length;
      await tester.pumpWidget(
        host(const ViewportTransform(zoom: 2, offset: Offset(10, 5))),
      );
      await tester.pumpAndSettle();
      expect(sink.samples.length, greaterThan(framesAfterInitial));
    });
  });
}
