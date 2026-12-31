// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A click on a high-fanout net's summary box lists the sinks it stands for;
// choosing one selects that pin, in a cone view that crossed module
// boundaries with the pin's real scope. A click on the box's wire selects
// the net.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/providers/viewport_transform_notifier.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/features/viewer/selection/schematic_hit_test.dart';
import 'package:netcrux/features/viewer/widgets/fanout_summary_menu.dart';
import 'package:netcrux/features/viewer/widgets/schematic_gesture_handler.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

const Size _kCanvasSize = Size(400, 300);

const FanoutSummary _box = FanoutSummary(
  netId: 2,
  index: 0,
  driverPortId: 'port:clk',
  groupBy: FanoutGroupBy.cellType,
  groupKey: r'$dff',
  sinkPortIds: <String>['ff2:CLK', 'ff3:CLK'],
  edgeIds: <String>['e_2_1', 'e_2_2'],
);

/// A clock port driving three flops, the first with its own wire, the
/// other two in one summary box at design (200, 100).
LaidOutGraph _graph() {
  SchematicCell flop(String id) => SchematicCell(
    id: id,
    kind: CellKind.flipFlop,
    type: r'$dff',
    ports: <SchematicPort>[
      SchematicPort(
        id: '$id:CLK',
        name: 'CLK',
        direction: PortDirection.input,
        side: SchematicPortSide.west,
      ),
    ],
  );
  NodePosition node(String id, double y) => NodePosition(
    id: id,
    bounds: BoundingBox(x: 100, y: y, width: 40, height: 30),
  );
  return LaidOutGraph(
    graph: SchematicGraph(
      moduleName: 'top',
      cells: <SchematicCell>[flop('ff1'), flop('ff2'), flop('ff3')],
      boundaryPorts: const <SchematicBoundaryPort>[
        SchematicBoundaryPort(
          id: 'port:clk',
          name: 'clk',
          direction: PortDirection.input,
          width: 1,
        ),
      ],
      edges: const <SchematicEdge>[
        SchematicEdge(
          id: 'e_2_0',
          sourcePortId: 'port:clk',
          targetPortId: 'ff1:CLK',
          netId: 2,
        ),
        SchematicEdge(
          id: 'e_2_1',
          sourcePortId: 'port:clk',
          targetPortId: 'ff2:CLK',
          netId: 2,
        ),
        SchematicEdge(
          id: 'e_2_2',
          sourcePortId: 'port:clk',
          targetPortId: 'ff3:CLK',
          netId: 2,
        ),
      ],
    ),
    layout: NetlistLayout(
      nodes: <NodePosition>[
        const NodePosition(
          id: 'port:clk',
          bounds: BoundingBox(x: 10, y: 10, width: 16, height: 16),
        ),
        node('ff1', 10),
        node('ff2', 200),
        node('ff3', 250),
        NodePosition(
          id: _box.id,
          bounds: const BoundingBox(x: 200, y: 100, width: 120, height: 24),
        ),
      ],
      edges: const <EdgeRoute>[
        EdgeRoute(
          id: 'e_2_0',
          points: <LayoutPoint>[LayoutPoint(26, 18), LayoutPoint(100, 18)],
        ),
        EdgeRoute(
          id: 'e_2_fanout0',
          points: <LayoutPoint>[
            LayoutPoint(26, 18),
            LayoutPoint(60, 18),
            LayoutPoint(60, 112),
            LayoutPoint(196, 112),
          ],
        ),
      ],
      bounds: const BoundingBox(x: 0, y: 0, width: 400, height: 300),
      fanoutSummaries: const <FanoutSummary>[_box],
    ),
  );
}

const HierarchyNode _top = HierarchyNode(path: <String>[], moduleName: 'top');
const HierarchyNode _regs = HierarchyNode(
  path: <String>['u_regs'],
  moduleName: 'regs',
);

/// [_graph] as a cone view that crossed into `u_regs`: the flops are that
/// module's, drawn as `top.u_regs.ff<n>` with their origins, and the box
/// stands for the drawn pins of two of them.
LaidOutGraph _crossingGraph() {
  String drawn(String id) => 'top.u_regs.$id';
  String drawnPin(String pin) => pin.startsWith('port:') ? pin : drawn(pin);
  final plain = _graph();
  SchematicCell flop(SchematicCell cell) => SchematicCell(
    id: drawn(cell.id),
    kind: cell.kind,
    type: cell.type,
    ports: <SchematicPort>[
      for (final port in cell.ports)
        SchematicPort(
          id: drawn(port.id),
          name: port.name,
          direction: port.direction,
          side: port.side,
        ),
    ],
  );
  final box = FanoutSummary(
    netId: -1,
    index: 0,
    driverPortId: 'port:clk',
    groupBy: FanoutGroupBy.cellType,
    groupKey: r'$dff',
    sinkPortIds: <String>[for (final s in _box.sinkPortIds) drawn(s)],
    edgeIds: <String>[for (final e in _box.edgeIds) '@top.u_regs/$e'],
  );
  return LaidOutGraph(
    graph: SchematicGraph(
      moduleName: 'top',
      cells: <SchematicCell>[for (final c in plain.graph.cells) flop(c)],
      boundaryPorts: plain.graph.boundaryPorts,
      edges: <SchematicEdge>[
        for (final e in plain.graph.edges)
          SchematicEdge(
            id: '@top.u_regs/${e.id}',
            sourcePortId: drawnPin(e.sourcePortId),
            targetPortId: drawnPin(e.targetPortId),
            netId: -1,
          ),
      ],
    ),
    layout: NetlistLayout(
      nodes: <NodePosition>[
        for (final n in plain.layout.nodes)
          if (n.id == _box.id)
            NodePosition(id: box.id, bounds: n.bounds)
          else
            NodePosition(
              id: n.id.startsWith('port:') ? n.id : drawn(n.id),
              bounds: n.bounds,
            ),
      ],
      edges: <EdgeRoute>[
        for (final e in plain.layout.edges)
          EdgeRoute(
            id: e.id == _box.wireId ? box.wireId : '@top.u_regs/${e.id}',
            points: e.points,
          ),
      ],
      bounds: plain.layout.bounds,
      fanoutSummaries: <FanoutSummary>[box],
    ),
    cone: ConeViewExtent(
      request: const ConeViewRequest(
        scope: _top,
        root: SelectedElement.cell(cellId: 'g_out'),
      ),
      scopeCellCount: 1,
      origins: <String, ElementOrigin>{
        for (final c in plain.graph.cells)
          drawn(c.id): ElementOrigin(scope: _regs, localId: c.id),
        for (final e in plain.graph.edges)
          '@top.u_regs/${e.id}': ElementOrigin(
            scope: _regs,
            localId: e.id,
            localNetId: e.netId,
          ),
      },
    ),
  );
}

void main() {
  /// Pumps the canvas over [_graph] (or [graph]) in [locale] and clicks the
  /// summary box.
  Future<ProviderContainer> openBox(
    WidgetTester tester, {
    Locale? locale,
    LaidOutGraph Function() graph = _graph,
  }) async {
    final container = ProviderContainer(
      overrides: [
        currentLaidOutGraphProvider.overrideWith((ref) async => graph()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: L10N.localizationsDelegates,
          supportedLocales: L10N.supportedLocales,
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 300,
                child: SchematicGestureHandler(
                  child: ColoredBox(color: Color(0xFF202024)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(SchematicGestureHandler)), _kCanvasSize);

    final transform = container.read(viewportTransformProvider);
    final topLeft = tester.getTopLeft(find.byType(SchematicGestureHandler));
    await tester.tapAt(
      topLeft + const Offset(260, 112) * transform.zoom + transform.offset,
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('the list opens in every shipped locale', (tester) async {
    for (final locale in L10N.supportedLocales) {
      await openBox(tester, locale: locale);
      expect(tester.takeException(), isNull, reason: '$locale');
      expect(find.text('ff2.CLK'), findsOneWidget, reason: '$locale');
      // The group name and the count lead the header in every locale.
      expect(
        find.textContaining('DFF ×2'),
        findsOneWidget,
        reason: '$locale',
      );
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a click on a box lists its sinks; a row selects the pin', (
    tester,
  ) async {
    final container = await openBox(tester);

    expect(
      find.text('DFF ×2 · 2 sinks without their own wire'),
      findsOneWidget,
    );
    expect(find.text('ff2.CLK'), findsOneWidget);
    expect(find.text('ff3.CLK'), findsOneWidget);
    // Opening the list selects nothing.
    expect(
      container.read(selectedElementProvider).primary,
      const SelectedElement.none(),
    );

    await tester.tap(find.text('ff3.CLK'));
    await tester.pumpAndSettle();
    expect(find.text('ff2.CLK'), findsNothing);
    expect(
      container.read(selectedElementProvider).primary,
      const SelectedElement.port(
        cellId: 'ff3',
        portId: 'ff3:CLK',
        portName: 'CLK',
      ),
    );
  });

  testWidgets('in a crossing cone a row selects the sink in its own scope', (
    tester,
  ) async {
    final container = await openBox(tester, graph: _crossingGraph);

    expect(find.text('top.u_regs.ff3.CLK'), findsOneWidget);
    await tester.tap(find.text('top.u_regs.ff3.CLK'));
    await tester.pumpAndSettle();
    expect(
      container.read(selectedElementProvider).primary,
      const SelectedElement.port(
        cellId: 'top.u_regs.ff3',
        portId: 'top.u_regs.ff3:CLK',
        portName: 'CLK',
        origin: ElementOrigin(scope: _regs, localId: 'ff3'),
      ),
    );
  });

  group('SchematicHitTester', () {
    const identity = ViewportTransform.identity;

    test('finds the box under a point, the card behind included', () {
      final tester = SchematicHitTester(laidOut: _graph(), transform: identity);
      expect(tester.fanoutSummaryAt(const Offset(260, 112)), _box);
      expect(tester.fanoutSummaryAt(const Offset(322, 98)), _box);
      expect(tester.fanoutSummaryAt(const Offset(120, 20)), isNull);
    });

    test('a click on the box wire selects the net by a wire it stands for', () {
      final tester = SchematicHitTester(laidOut: _graph(), transform: identity);
      expect(
        tester.hitTest(const Offset(150, 112)),
        const SelectedElement.wire(edgeId: 'e_2_1', netId: 2),
      );
    });
  });

  test('a sink row names the cell and the pin, or the module port', () {
    expect(fanoutSinkRowText('u_core.q_reg:CLK'), 'u_core.q_reg.CLK');
    expect(fanoutSinkRowText(r'$dff$x.v:3$1:CLK'), r'$dff$x.v:3$1.CLK');
    expect(fanoutSinkRowText('port:out'), 'out');
  });
}
