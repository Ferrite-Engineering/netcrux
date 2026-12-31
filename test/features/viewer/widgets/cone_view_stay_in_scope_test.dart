// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Stay in this scope switch in the cone-view bar (netcrux#104).

import 'package:crux_a11y/crux_a11y.dart' show CruxSwitch;
import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/features/viewer/widgets/cone_view_banner.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

import '../../../helpers/telemetry_test_overrides.dart';

const _scope = HierarchyNode(path: <String>[], moduleName: 'top');

LaidOutGraph _laidOut(ConeViewRequest cone, {bool fellBack = false}) =>
    LaidOutGraph(
      graph: const SchematicGraph(
        moduleName: 'top',
        cells: <SchematicCell>[
          SchematicCell(
            id: 'u_add',
            kind: CellKind.generic,
            type: r'$add',
            ports: <SchematicPort>[],
          ),
        ],
        boundaryPorts: <SchematicBoundaryPort>[],
        edges: <SchematicEdge>[],
      ),
      layout: const NetlistLayout(
        nodes: <NodePosition>[
          NodePosition(
            id: 'u_add',
            bounds: BoundingBox(x: 0, y: 0, width: 10, height: 10),
          ),
        ],
        edges: <EdgeRoute>[],
        bounds: BoundingBox(x: 0, y: 0, width: 10, height: 10),
      ),
      cone: ConeViewExtent(
        request: cone,
        scopeCellCount: 4,
        crossingFellBack: fellBack,
      ),
    );

Future<ProviderContainer> _pump(
  WidgetTester tester,
  ConeViewRequest cone, {
  Locale locale = const Locale('en'),
  bool fellBack = false,
}) async {
  final container = ProviderContainer(
    overrides: [
      ...netcruxTelemetryTestOverrides(),
      currentLaidOutGraphProvider.overrideWith((ref) async {
        return _laidOut(
          ref.watch(coneViewProvider) ?? cone,
          fellBack: fellBack,
        );
      }),
    ],
  );
  addTearDown(container.dispose);
  container.read(coneViewProvider.notifier).show(cone);
  await container.read(currentLaidOutGraphProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10N.localizationsDelegates,
        supportedLocales: L10N.supportedLocales,
        home: const Scaffold(body: ConeViewBanner()),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  const limited = ConeViewRequest(
    scope: _scope,
    root: SelectedElement.cell(cellId: 'u_add'),
  );

  testWidgets('off by default; turning it on keeps the cone in the scope', (
    tester,
  ) async {
    final container = await _pump(tester, limited);
    expect(find.text('Stay in this scope'), findsOneWidget);
    final toggle = find.byType(CruxSwitch);
    expect(tester.widget<CruxSwitch>(toggle).value, isFalse);
    expect(
      tester.getSemantics(toggle),
      matchesSemantics(
        label: 'Stay in this scope',
        hasToggledState: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await tester.tap(toggle);
    await tester.pump();
    expect(container.read(coneViewProvider)?.stayInScope, isTrue);
    await tester.pumpAndSettle();
    expect(tester.widget<CruxSwitch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pump();
    expect(container.read(coneViewProvider)?.stayInScope, isFalse);
  });

  testWidgets('with All levels it is off and can be turned on: the Pro walk '
      'crosses too', (tester) async {
    final container = await _pump(tester, limited.withDepth(null));
    final toggle = find.byType(CruxSwitch);
    expect(tester.widget<CruxSwitch>(toggle).value, isFalse);
    expect(tester.widget<CruxSwitch>(toggle).onChanged, isNotNull);
    await tester.tap(toggle);
    await tester.pump();
    expect(container.read(coneViewProvider)?.stayInScope, isTrue);
    expect(container.read(coneViewProvider)?.isTransitive, isTrue);
  });

  testWidgets('the setting outlives the cone view: the next cone and the '
      "tab's Cone of Influence trace use it", (tester) async {
    final container = await _pump(tester, limited);
    await tester.tap(find.byType(CruxSwitch));
    await tester.pump();
    container.read(coneViewProvider.notifier).exit();
    expect(container.read(coneViewProvider), isNull);
    expect(container.read(coneViewProvider.notifier).stayInScope, isTrue);
  });

  testWidgets('a cone that could not be drawn across modules shows it on '
      'and fixed', (tester) async {
    // The canvas drew the cone in one scope (a drawn id would name two
    // things): the bar must not claim a crossing it does not draw.
    final container = await _pump(tester, limited, fellBack: true);
    final toggle = find.byType(CruxSwitch);
    expect(tester.widget<CruxSwitch>(toggle).value, isTrue);
    expect(tester.widget<CruxSwitch>(toggle).onChanged, isNull);
    await tester.tap(toggle);
    await tester.pump();
    expect(container.read(coneViewProvider)?.stayInScope, isFalse);
  });

  for (final (locale, label) in <(Locale, String)>[
    (const Locale('ja'), 'このスコープ内にとどまる'),
    (const Locale('ko'), '이 스코프 안에 머무르기'),
    (const Locale('zh'), '停留在此作用域'),
    (const Locale('zh', 'CN'), '停留在此作用域'),
  ]) {
    testWidgets('is labelled in $locale', (tester) async {
      await _pump(tester, limited, locale: locale);
      expect(find.text(label), findsOneWidget);
    });
  }
}
