// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0
// LOCALE_SWEEP_EXEMPT: measures the bar's colours, which no locale changes;
// cone_view_banner_test.dart sweeps the bar's locales.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/netcrux_theme.dart';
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
import '../../../helpers/wcag_contrast.dart';

// The cone-view bar under the operating system's "increase contrast"
// setting. The high-contrast theme's maximum-contrast scheme turns the
// secondary container light on dark and dark on light; the bar's own text
// reads on it in its matched colour, but the bar's tertiary button labels in
// the primary colour, which sinks into that container. Under high contrast
// the bar is outlined on the surface instead. Every ratio is the WCAG 2.1
// formula computed here (helpers/wcag_contrast.dart): text at least 7:1 and
// at least what the standard theme gives, the outline at least 3:1.

const _request = ConeViewRequest(
  scope: HierarchyNode(path: <String>[], moduleName: 'top'),
  root: SelectedElement.cell(cellId: 'u_add'),
);

LaidOutGraph _laidOut() => const LaidOutGraph(
  graph: SchematicGraph(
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
  layout: NetlistLayout(
    nodes: <NodePosition>[
      NodePosition(
        id: 'u_add',
        bounds: BoundingBox(x: 0, y: 0, width: 10, height: 10),
      ),
    ],
    edges: <EdgeRoute>[],
    bounds: BoundingBox(x: 0, y: 0, width: 10, height: 10),
  ),
  cone: ConeViewExtent(request: _request, scopeCellCount: 64),
);

/// What the bar draws: its fill, its outline (null when none), and the
/// colours of its summary, its Stay in this scope label and its Show Whole
/// Scope button label.
typedef _Bar = ({
  Color fill,
  BorderSide? outline,
  Color summary,
  Color stayLabel,
  Color exitLabel,
});

Future<_Bar> _pumpBar(
  WidgetTester tester, {
  required Brightness brightness,
  required bool highContrast,
}) async {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(highContrast: highContrast);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final dark = brightness == Brightness.dark;
  final theme = highContrast
      ? (dark
            ? NetcruxTheme.highContrastDark()
            : NetcruxTheme.highContrastLight())
      : (dark ? NetcruxTheme.dark() : NetcruxTheme.light());
  final container = ProviderContainer(
    overrides: [
      ...netcruxTelemetryTestOverrides(),
      currentLaidOutGraphProvider.overrideWith((ref) async => _laidOut()),
    ],
  );
  addTearDown(container.dispose);
  container.read(coneViewProvider.notifier).show(_request);
  await container.read(currentLaidOutGraphProvider.future);
  // A fresh tree, so the theme is not animated from the last pump's.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: L10N.localizationsDelegates,
        supportedLocales: L10N.supportedLocales,
        home: const Scaffold(body: ConeViewBanner()),
      ),
    ),
  );
  await tester.pump();
  final l10n = L10N.of(tester.element(find.byType(ConeViewBanner)));
  final material = tester.widget<Material>(
    find
        .descendant(
          of: find.byType(ConeViewBanner),
          matching: find.byType(Material),
        )
        .first,
  );
  final shape = material.shape;
  Color textColor(String text) =>
      tester.widget<Text>(find.text(text)).style!.color!;
  return (
    fill: material.color!,
    outline: shape is OutlinedBorder ? shape.side : null,
    summary: textColor(l10n.coneViewSummary('u_add', 1, 64)),
    stayLabel: textColor(l10n.coneViewStayInScope),
    exitLabel: textColor(l10n.actionExitConeView),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    group('cone view bar under high contrast, ${brightness.name}', () {
      testWidgets('text at least 7:1 and at least the standard theme', (
        tester,
      ) async {
        final standard = await _pumpBar(
          tester,
          brightness: brightness,
          highContrast: false,
        );
        final high = await _pumpBar(
          tester,
          brightness: brightness,
          highContrast: true,
        );
        for (final (what, pick) in <(String, Color Function(_Bar))>[
          ('summary', (b) => b.summary),
          ('Stay in this scope', (b) => b.stayLabel),
          ('Show Whole Scope', (b) => b.exitLabel),
        ]) {
          final ratio = wcagContrast(pick(high), high.fill);
          expect(ratio, greaterThanOrEqualTo(7), reason: what);
          expect(
            ratio,
            greaterThanOrEqualTo(wcagContrast(pick(standard), standard.fill)),
            reason: '$what against the standard theme',
          );
        }
      });

      testWidgets('outlined at least 3:1; the standard theme keeps its '
          'tint and draws no outline', (tester) async {
        final standard = await _pumpBar(
          tester,
          brightness: brightness,
          highContrast: false,
        );
        expect(standard.outline, isNull);
        final scheme = brightness == Brightness.dark
            ? NetcruxTheme.dark().colorScheme
            : NetcruxTheme.light().colorScheme;
        expect(standard.fill, scheme.secondaryContainer);

        final high = await _pumpBar(
          tester,
          brightness: brightness,
          highContrast: true,
        );
        expect(high.outline, isNotNull);
        expect(high.outline!.width, greaterThanOrEqualTo(2));
        expect(
          wcagContrast(high.outline!.color, high.fill),
          greaterThanOrEqualTo(3),
        );
      });
    });
  }
}
