// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The overlay files' marks on the canvas: a marked cell is outlined 4 units
// outside its body and tinted by its fill, a module port outlined, a pin a
// dot; a trace that dims an element draws its mark faint; and with no marks
// the canvas paints exactly as before. Geometry from `badgeGraph`: `u_and`
// at (20, 30) 80 x 60 with pin `u_and:Y` at (76, 28) 4 x 4 inside it,
// `port:y` at (160, 30) 16 x 16.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

import 'annotation_badge_layout_test.dart' show badgeGraph;

final ThemeData _theme = ThemeData.light();

List<RecordedInvocation> _paint(
  LaidOutGraph graph,
  NetOverlayScopeMarks? marks, {
  TraceOverlay overlay = TraceOverlay.empty,
}) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: graph,
    transform: ViewportTransform.identity,
    theme: _theme,
    statsSink: const NoopRenderStatsSink(),
    overlay: overlay,
    overlayMarks: marks,
  )..layout(BoxConstraints.tight(const Size(800, 800)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  return (context.canvas as TestRecordingCanvas).invocations;
}

/// The (rect, paint) of every drawRect in [rgb] (alpha ignored).
List<(Rect, Paint)> _rects(List<RecordedInvocation> calls, int rgb) => [
  for (final call in calls)
    if (call.invocation.memberName == #drawRect &&
        ((call.invocation.positionalArguments[1] as Paint).color.toARGB32() &
                0xFFFFFF) ==
            rgb)
      (
        call.invocation.positionalArguments[0] as Rect,
        call.invocation.positionalArguments[1] as Paint,
      ),
];

/// Two nets: `u_a:Y` to `port:y` (net 4, wires (100, 60) to (160, 38) and
/// (100, 70) to (160, 90)) and `u_b:Y` to `port:z` (net 5, wire (100, 160)
/// to (160, 138)). A wire's net is read from its `e_<net>_<k>` id.
///
/// With [crossing], net 4's two wires are wires of another module in a cone
/// view that crossed module boundaries: `@top.u/e_4_0` and `@top.u/e_4_1`,
/// drawn as net -1, which their ids do not carry. [summaries] are the
/// layout's summary boxes (no box node is placed).
LaidOutGraph _twoNets({
  bool crossing = false,
  List<FanoutSummary> summaries = const <FanoutSummary>[],
}) {
  final net4 = crossing ? -1 : 4;
  String wire4(int k) => crossing ? '@top.u/e_4_$k' : 'e_4_$k';
  SchematicCell gate(String id) => SchematicCell(
    id: id,
    kind: CellKind.andGate,
    type: r'$and',
    ports: <SchematicPort>[
      SchematicPort(
        id: '$id:Y',
        name: 'Y',
        direction: PortDirection.output,
        side: SchematicPortSide.east,
      ),
    ],
  );
  SchematicBoundaryPort port(String name) => SchematicBoundaryPort(
    id: 'port:$name',
    name: name,
    direction: PortDirection.output,
    width: 1,
  );
  final graph = SchematicGraph(
    moduleName: 'top',
    cells: <SchematicCell>[gate('u_a'), gate('u_b')],
    boundaryPorts: <SchematicBoundaryPort>[port('y'), port('z')],
    edges: <SchematicEdge>[
      SchematicEdge(
        id: wire4(0),
        sourcePortId: 'u_a:Y',
        targetPortId: 'port:y',
        netId: net4,
      ),
      SchematicEdge(
        id: wire4(1),
        sourcePortId: 'u_a:Y',
        targetPortId: 'port:y',
        netId: net4,
      ),
      const SchematicEdge(
        id: 'e_5_0',
        sourcePortId: 'u_b:Y',
        targetPortId: 'port:z',
        netId: 5,
      ),
    ],
  );
  final layout = NetlistLayout(
    nodes: const <NodePosition>[
      NodePosition(
        id: 'u_a',
        bounds: BoundingBox(x: 20, y: 30, width: 80, height: 60),
      ),
      NodePosition(
        id: 'u_b',
        bounds: BoundingBox(x: 20, y: 130, width: 80, height: 60),
      ),
      NodePosition(
        id: 'port:y',
        bounds: BoundingBox(x: 160, y: 30, width: 16, height: 16),
      ),
      NodePosition(
        id: 'port:z',
        bounds: BoundingBox(x: 160, y: 130, width: 16, height: 16),
      ),
    ],
    edges: <EdgeRoute>[
      EdgeRoute(
        id: wire4(0),
        points: const <LayoutPoint>[LayoutPoint(100, 60), LayoutPoint(160, 38)],
      ),
      EdgeRoute(
        id: wire4(1),
        points: const <LayoutPoint>[LayoutPoint(100, 70), LayoutPoint(160, 90)],
      ),
      const EdgeRoute(
        id: 'e_5_0',
        points: <LayoutPoint>[LayoutPoint(100, 160), LayoutPoint(160, 138)],
      ),
    ],
    bounds: const BoundingBox(x: 0, y: 0, width: 200, height: 200),
    fanoutSummaries: summaries,
  );
  return LaidOutGraph(graph: graph, layout: layout);
}

/// The paths stroked in [rgb] (alpha ignored).
List<Path> _paths(List<RecordedInvocation> calls, int rgb) => <Path>[
  for (final call in calls)
    if (call.invocation.memberName == #drawPath &&
        ((call.invocation.positionalArguments[1] as Paint).color.toARGB32() &
                0xFFFFFF) ==
            rgb)
      call.invocation.positionalArguments[0] as Path,
];

/// How many stroked paths are made of more than one piece: a dashed wire.
int _dashedPaths(List<RecordedInvocation> calls) => <RecordedInvocation>[
  for (final call in calls)
    if (call.invocation.memberName == #drawPath &&
        (call.invocation.positionalArguments[0] as Path)
                .computeMetrics()
                .length >
            1)
      call,
].length;

String _describe(List<RecordedInvocation> calls) => <String>[
  for (final call in calls)
    '${call.invocation.memberName} ${call.invocation.positionalArguments}',
].join('\n');

void main() {
  test('a cell is outlined outside its body and tinted by its fill', () {
    final calls = _paint(
      badgeGraph(),
      const NetOverlayScopeMarks(
        cells: <String, NetOverlayLook>{
          'u_and': NetOverlayLook(
            color: 0xffd62728,
            width: 3,
            fill: 0x40123456,
          ),
        },
      ),
    );
    const body = Rect.fromLTRB(16, 26, 104, 94);
    final red = _rects(calls, 0xd62728);
    expect(red.map((r) => r.$1), <Rect>[body]);
    expect(red.single.$2.style, PaintingStyle.stroke);
    expect(red.single.$2.strokeWidth, 3);
    final tint = _rects(calls, 0x123456);
    expect(tint.map((r) => r.$1), <Rect>[body]);
    expect(tint.single.$2.color.a, closeTo(0x40 / 255, 0.01));
  });

  test('a severity alone outlines in its colour and badges the corner', () {
    final calls = _paint(
      badgeGraph(),
      const NetOverlayScopeMarks(
        ports: <String, NetOverlayLook>{
          'port:y': NetOverlayLook(severity: NetOverlaySeverity.warning),
        },
      ),
    );
    expect(_rects(calls, 0xff7f0e).map((r) => r.$1), <Rect>[
      const Rect.fromLTRB(156, 26, 180, 50),
    ]);
    final badges = [
      for (final call in calls)
        if (call.invocation.memberName == #drawCircle &&
            call.invocation.positionalArguments[0] == const Offset(180, 26))
          call,
    ];
    expect(badges, isNotEmpty);
  });

  test('a pin is a dot at its centre', () {
    final calls = _paint(
      badgeGraph(),
      const NetOverlayScopeMarks(
        pins: <String, NetOverlayLook>{
          'u_and:Y': NetOverlayLook(color: 0xff00aa00),
        },
      ),
    );
    final dots = [
      for (final call in calls)
        if (call.invocation.memberName == #drawCircle &&
            ((call.invocation.positionalArguments[2] as Paint).color
                        .toARGB32() &
                    0xFFFFFF) ==
                0x00aa00)
          call.invocation.positionalArguments[0] as Offset,
    ];
    expect(dots, <Offset>[const Offset(98, 60)]);
  });

  test('a trace that dims the cell draws its mark faint', () {
    const marks = NetOverlayScopeMarks(
      cells: <String, NetOverlayLook>{
        'u_and': NetOverlayLook(color: 0xffd62728),
      },
    );
    final dimmed = _paint(
      badgeGraph(),
      marks,
      overlay: const TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: <String>{'u_or'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{},
      ),
    );
    expect(_rects(dimmed, 0xd62728).single.$2.color.a, closeTo(0.35, 0.01));
    final lit = _paint(
      badgeGraph(),
      marks,
      overlay: const TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: <String>{'u_and'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{},
      ),
    );
    expect(_rects(lit, 0xd62728).single.$2.color.a, 1);
  });

  test('with no marks the canvas paints exactly as without the seam', () {
    final without = _describe(_paint(badgeGraph(), null));
    expect(
      _describe(_paint(badgeGraph(), NetOverlayScopeMarks.empty)),
      without,
    );
    expect(
      _describe(
        _paint(
          badgeGraph(),
          const NetOverlayScopeMarks(
            cells: <String, NetOverlayLook>{
              'u_elsewhere': NetOverlayLook(color: 0xffd62728),
            },
          ),
        ),
      ),
      without,
    );
  });

  test('two nets marked by identical items each get their badge', () {
    // A report flags many nets with one message: the looks are equal, and
    // each net is still badged, once, at the middle of its first wire's
    // first segment.
    const look = NetOverlayLook(
      severity: NetOverlaySeverity.warning,
      notes: <NetOverlayNote>[
        NetOverlayNote(
          severity: NetOverlaySeverity.warning,
          message: 'unsynchronised crossing',
          source: 'cdc',
        ),
      ],
    );
    final calls = _paint(
      _twoNets(),
      const NetOverlayScopeMarks(nets: <int, NetOverlayLook>{4: look, 5: look}),
    );
    final badges = <Offset>[
      for (final call in calls)
        if (call.invocation.memberName == #drawCircle &&
            ((call.invocation.positionalArguments[2] as Paint).color
                        .toARGB32() &
                    0xFFFFFF) ==
                0xff7f0e)
          call.invocation.positionalArguments[0] as Offset,
    ];
    // Net 5's one wire, and one of net 4's two wires (whichever the scene
    // walks first), never both.
    expect(badges, hasLength(2));
    expect(badges, contains(const Offset(130, 149)));
    expect(
      badges.where(
        (b) => b == const Offset(130, 49) || b == const Offset(130, 80),
      ),
      hasLength(1),
    );
  });

  test('a net of another module in a crossing cone is marked by its drawn '
      'net', () {
    // The marks of a crossing cone are by drawn ids
    // (`crossingConeOverlayMarks`): the other module's net 4 is drawn as
    // -1, and its wires, whose ids name no net, are marked by it; the own
    // scope's net 5 is not.
    final calls = _paint(
      _twoNets(crossing: true),
      const NetOverlayScopeMarks(
        nets: <int, NetOverlayLook>{-1: NetOverlayLook(color: 0xffd62728)},
      ),
    );
    final marked = _paths(calls, 0xd62728);
    expect(marked, hasLength(2));
    expect(
      marked.map((p) => p.getBounds().top),
      unorderedEquals(<double>[38, 70]),
    );
  });

  test('a net of another module with a summary box is drawn dashed', () {
    // Net -1's box (no node placed): both of its drawn wires are dashed, as
    // a net with a box is in one scope; the own net 5 is not.
    const box = FanoutSummary(
      netId: -1,
      index: 0,
      driverPortId: 'u_a:Y',
      groupBy: FanoutGroupBy.cellType,
      groupKey: r'$dff',
      sinkPortIds: <String>['top.u.q:CLK'],
      edgeIds: <String>['@top.u/e_4_2'],
    );
    expect(_dashedPaths(_paint(_twoNets(crossing: true), null)), 0);
    expect(
      _dashedPaths(
        _paint(
          _twoNets(crossing: true, summaries: const <FanoutSummary>[box]),
          null,
        ),
      ),
      2,
    );
  });
}
