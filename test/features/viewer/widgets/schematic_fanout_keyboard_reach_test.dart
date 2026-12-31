// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A high-fanout net's summary box can be reached and opened without a
// pointer: the Alt+Arrow walk visits it after the cells and ports the scope
// draws, announces it by its label, Enter (or the Menu key) opens the list of
// the sinks it stands for, and the list's rows are walked with the arrow keys.
// The walk's announcements are pinned as a transcript in `goldens/`, as the
// focus walks of the other surfaces are; a change in what is announced is a
// change to review.

import 'dart:io';

import 'package:crux_a11y/crux_a11y_testing.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/selection/schematic_keyboard_navigator.dart';
import 'package:netcrux/features/viewer/widgets/schematic_gesture_handler.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

import '../../../helpers/cxp_test_overrides.dart';

const String _golden =
    'test/features/viewer/widgets/goldens/fanout_summary_keyboard_walk.txt';

const FanoutSummary _clockBox = FanoutSummary(
  netId: 2,
  index: 0,
  driverPortId: 'port:clk',
  groupBy: FanoutGroupBy.cellType,
  groupKey: r'$dff',
  sinkPortIds: <String>['ff2:CLK', 'ff3:CLK'],
  edgeIds: <String>['e_2_1', 'e_2_2'],
);

/// A second net with a box of its own, below the first.
const FanoutSummary _resetBox = FanoutSummary(
  netId: 3,
  index: 0,
  driverPortId: 'port:rst',
  groupBy: FanoutGroupBy.cellType,
  groupKey: r'$adff',
  sinkPortIds: <String>['ff4:ARST'],
  edgeIds: <String>['e_3_1'],
);

SchematicCell _flop(String id, {String pin = 'CLK', String type = r'$dff'}) =>
    SchematicCell(
      id: id,
      kind: CellKind.flipFlop,
      type: type,
      ports: <SchematicPort>[
        SchematicPort(
          id: '$id:$pin',
          name: pin,
          direction: PortDirection.input,
          side: SchematicPortSide.west,
        ),
      ],
    );

NodePosition _node(String id, double x, double y) => NodePosition(
  id: id,
  bounds: BoundingBox(x: x, y: y, width: 40, height: 30),
);

/// A clock port driving three flops (the first with its own wire, the other
/// two in `_clockBox`) and a reset port driving two (`_resetBox` holds one).
final LaidOutGraph _graph = LaidOutGraph(
  graph: SchematicGraph(
    moduleName: 'top',
    cells: <SchematicCell>[
      _flop('ff1'),
      _flop('ff2'),
      _flop('ff3'),
      _flop('ff4', pin: 'ARST', type: r'$adff'),
    ],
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
      _node('ff1', 100, 10),
      _node('ff2', 100, 200),
      _node('ff3', 100, 250),
      _node('ff4', 100, 280),
      NodePosition(
        id: _clockBox.id,
        bounds: const BoundingBox(x: 200, y: 100, width: 120, height: 24),
      ),
      NodePosition(
        id: _resetBox.id,
        bounds: const BoundingBox(x: 200, y: 140, width: 120, height: 24),
      ),
    ],
    edges: const <EdgeRoute>[
      EdgeRoute(
        id: 'e_2_0',
        points: <LayoutPoint>[LayoutPoint(26, 18), LayoutPoint(100, 18)],
      ),
    ],
    bounds: const BoundingBox(x: 0, y: 0, width: 400, height: 300),
    fanoutSummaries: const <FanoutSummary>[_clockBox, _resetBox],
  ),
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  final container = ProviderContainer(
    overrides: [
      ...netcruxCxpOffTestOverrides(),
      currentLaidOutGraphProvider.overrideWith((ref) async => _graph),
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
              child: SchematicGestureHandler(child: SizedBox.expand()),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _alt(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  await tester.pump();
}

SelectedElement _primary(ProviderContainer container) =>
    container.read(selectedElementProvider).primary;

/// [_clockBox] as the walk selects it: the wire it ends.
const SelectedElement _clockBoxStop = SelectedElement.wire(
  edgeId: 'e_2_fanout0',
  netId: 2,
);

void _expectTranscriptGolden(List<String> messages) {
  final actual = '${messages.join('\n')}\n';
  final file = File(_golden);
  if (autoUpdateGoldenFiles) {
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(actual);
    return;
  }
  expect(
    file.existsSync(),
    isTrue,
    reason: 'No walk golden at $_golden. Run flutter test --update-goldens.',
  );
  expect(
    actual,
    file.readAsStringSync().replaceAll('\r\n', '\n'),
    reason: 'The announced walk changed; if intended, --update-goldens.',
  );
}

void main() {
  testWidgets('the walk reaches every box after the cells and ports, each '
      'announced by its label', (tester) async {
    final recorder = AnnouncementRecorder.attach(tester);
    final container = await _pump(tester);

    final visited = <SelectedElement>[];
    // Four cells and a port, two boxes, then back to the first stop.
    for (var i = 0; i < 8; i++) {
      await _alt(tester, LogicalKeyboardKey.arrowDown);
      visited.add(_primary(container));
    }

    expect(visited.sublist(5, 7), const <SelectedElement>[
      _clockBoxStop,
      SelectedElement.wire(edgeId: 'e_3_fanout0', netId: 3),
    ]);
    expect(visited.last, visited.first, reason: 'the walk wraps');
    _expectTranscriptGolden(recorder.messages);

    // And back from the first stop to the last box.
    await _alt(tester, LogicalKeyboardKey.arrowUp);
    expect(
      _primary(container),
      const SelectedElement.wire(edgeId: 'e_3_fanout0', netId: 3),
    );
  });

  testWidgets('Enter on a box opens its sink list, and the rows are walked '
      'with the arrow keys', (tester) async {
    final container = await _pump(tester);
    for (var i = 0; i < 6; i++) {
      await _alt(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(_primary(container), _clockBoxStop);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.text('DFF ×2 · 2 sinks without their own wire'),
      findsOneWidget,
    );
    expect(find.text('ff2.CLK'), findsOneWidget);
    expect(find.text('ff3.CLK'), findsOneWidget);

    String focusedRow() {
      final focus = FocusManager.instance.primaryFocus;
      final texts = <String>[];
      void walk(Element element) {
        final widget = element.widget;
        if (widget is Text && widget.data != null) texts.add(widget.data!);
        element.visitChildElements(walk);
      }

      focus?.context?.visitChildElements(walk);
      return texts.join();
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final first = focusedRow();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final second = focusedRow();
    expect(<String>[first, second], <String>['ff2.CLK', 'ff3.CLK']);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedRow(), 'ff2.CLK');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('ff2.CLK'), findsNothing);
    expect(
      _primary(container),
      const SelectedElement.port(
        cellId: 'ff3',
        portId: 'ff3:CLK',
        portName: 'CLK',
      ),
    );
  });

  testWidgets('the Menu key on a box opens the same list, and Escape closes '
      'it with focus back on the canvas', (tester) async {
    final container = await _pump(tester);
    for (var i = 0; i < 6; i++) {
      await _alt(tester, LogicalKeyboardKey.arrowDown);
    }
    final canvasFocus = FocusManager.instance.primaryFocus;

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('ff2.CLK'), findsOneWidget);
    // No element menu: a box has no Copy Path or Trace Fan-in of its own.
    expect(find.text('Copy Path'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('ff2.CLK'), findsNothing);
    expect(FocusManager.instance.primaryFocus, canvasFocus);
    expect(_primary(container), _clockBoxStop);
  });

  testWidgets('Alt+Right on a box says what it is instead of reporting no '
      'connections', (tester) async {
    final recorder = AnnouncementRecorder.attach(tester);
    await _pump(tester);
    for (var i = 0; i < 6; i++) {
      await _alt(tester, LogicalKeyboardKey.arrowDown);
    }
    recorder.messages.clear();

    await _alt(tester, LogicalKeyboardKey.arrowRight);

    expect(recorder.messages, <String>[
      'Summary box DFF ×2. Press Enter to list its sinks.',
    ]);
  });

  test('the box stops are the wires the boxes end, in layout order', () {
    final navigator = SchematicKeyboardNavigator(_graph);
    expect(navigator.summaryBoxes, const <SelectedElement>[
      _clockBoxStop,
      SelectedElement.wire(edgeId: 'e_3_fanout0', netId: 3),
    ]);
    expect(navigator.summaryOf(_clockBoxStop), _clockBox);
    // A wire a net routes to a sink is not a box.
    expect(
      navigator.summaryOf(
        const SelectedElement.wire(edgeId: 'e_2_0', netId: 2),
      ),
      isNull,
    );
    // A box is its own anchor and has a place to be brought into view.
    expect(navigator.anchorFor(_clockBoxStop), _clockBoxStop);
    expect(
      navigator.boundsOf(_clockBoxStop),
      const BoundingBox(x: 200, y: 100, width: 120, height: 24),
    );
  });

  group('locale sweep', () {
    for (final (locale, text) in <(Locale, String)>[
      (const Locale('zh', 'CN'), '汇总框 DFF ×2。按 Enter 键列出其汇点。'),
      (const Locale('zh'), '汇总框 DFF ×2。按 Enter 键列出其汇点。'),
      (const Locale('ja'), 'サマリーボックス DFF ×2。Enter キーでシンクの一覧を開きます。'),
      (const Locale('ko'), '요약 상자 DFF ×2. Enter를 누르면 싱크 목록이 열립니다.'),
    ]) {
      testWidgets('the box is announced in $locale', (tester) async {
        final recorder = AnnouncementRecorder.attach(tester);
        await _pump(tester, locale: locale);
        for (var i = 0; i < 6; i++) {
          await _alt(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(recorder.messages.last, text);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
