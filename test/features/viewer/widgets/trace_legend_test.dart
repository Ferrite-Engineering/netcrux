// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/core/shortcuts/shortcut_bindings.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/features/viewer/services/clear_schematic_paint.dart';
import 'package:netcrux/features/viewer/widgets/trace_legend.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// The trace legend (netcrux#107): a row per trace on show, each with a
/// remove button a screen reader names by the row, Escape in it clearing
/// every trace, and nothing drawn with no trace on show. Expected strings
/// are the English ARB's, written out.

TraceOverlay _members(Set<String> cells, TraceOverlayMode mode) => TraceOverlay(
  mode: mode,
  highlightedCellIds: cells,
  highlightedEdgeIds: const <String>{},
  highlightedBoundaryPortIds: const <String>{},
);

void _addTwo(ProviderContainer container) {
  container.read(traceOverlayProvider.notifier)
    ..add(
      root: const SelectedElementCell(cellId: 'u_alu'),
      rootLabel: 'u_alu',
      source: TraceSource.fanTrace,
      members: _members(<String>{'u_alu'}, TraceOverlayMode.fanout),
    )
    ..add(
      root: const SelectedElementCell(cellId: 'q_reg'),
      rootLabel: 'q_reg',
      source: TraceSource.coneOfInfluence,
      members: _members(<String>{'q_reg'}, TraceOverlayMode.fanin),
    );
}

Future<ProviderContainer> _pump(WidgetTester tester, {Locale? locale}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10N.localizationsDelegates,
        supportedLocales: L10N.supportedLocales,
        home: const Scaffold(
          body: Align(alignment: Alignment.topLeft, child: TraceLegend()),
        ),
      ),
    ),
  );
  return container;
}

void main() {
  testWidgets('no trace on show draws nothing', (tester) async {
    await _pump(tester);
    expect(find.byKey(const ValueKey<String>('traceLegend')), findsNothing);
  });

  // Every shipped locale has the strings; zh_CN and ja shown, their entry
  // written with the full-width colon.
  for (final (locale, title, entry) in <(Locale, String, String)>[
    (const Locale('zh', 'CN'), '追踪', 'u_alu：扇出'),
    (const Locale('ja'), 'トレース', 'u_alu：ファンアウト'),
    (const Locale('ko'), '추적', 'u_alu: 팬아웃'),
  ]) {
    testWidgets('the legend reads in $locale', (tester) async {
      final container = await _pump(tester, locale: locale);
      _addTwo(container);
      await tester.pump();
      expect(find.text(title), findsOneWidget);
      expect(find.text(entry), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a row per trace, oldest first, its root and its kind', (
    tester,
  ) async {
    final container = await _pump(tester);
    _addTwo(container);
    await tester.pump();
    expect(find.text('Traces'), findsOneWidget);
    expect(find.text('u_alu: fan-out'), findsOneWidget);
    expect(find.text('q_reg: cone of influence, fan-in'), findsOneWidget);
    final first = tester.getTopLeft(find.text('u_alu: fan-out'));
    final second = tester.getTopLeft(
      find.text('q_reg: cone of influence, fan-in'),
    );
    expect(first.dy, lessThan(second.dy));
  });

  testWidgets('each remove button is a button named by its row, and removes '
      'that trace alone', (tester) async {
    final handle = tester.ensureSemantics();
    final container = await _pump(tester);
    _addTwo(container);
    await tester.pump();

    final remove = find.bySemanticsLabel('Remove trace u_alu: fan-out');
    expect(remove, findsOneWidget);
    expect(
      tester.getSemantics(remove),
      matchesSemantics(
        label: 'Remove trace u_alu: fan-out',
        isButton: true,
        hasTapAction: true,
        isFocusable: true,
        hasEnabledState: true,
        isEnabled: true,
        hasFocusAction: true,
      ),
    );
    expect(
      find.bySemanticsLabel('Remove trace q_reg: cone of influence, fan-in'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('2 traces on show. Escape clears them all.'),
      findsOneWidget,
    );

    await tester.tap(remove);
    await tester.pump();
    final left = container.read(traceOverlayProvider).layers;
    expect(left.map((l) => l.rootLabel), <String>['q_reg']);
    expect(find.text('u_alu: fan-out'), findsNothing);
    expect(
      find.bySemanticsLabel('1 trace on show. Escape clears it.'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('removing the last trace hides the legend', (tester) async {
    final container = await _pump(tester);
    container
        .read(traceOverlayProvider.notifier)
        .add(
          root: const SelectedElementCell(cellId: 'u_alu'),
          rootLabel: 'u_alu',
          source: TraceSource.xTrace,
          members: _members(<String>{'u_alu'}, TraceOverlayMode.fanin),
        );
    await tester.pump();
    expect(find.text('u_alu: X-Trace'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(container.read(traceOverlayProvider).isEmpty, isTrue);
    expect(find.byKey(const ValueKey<String>('traceLegend')), findsNothing);
  });

  testWidgets('Escape with the focus in the legend clears every trace', (
    tester,
  ) async {
    final container = await _pump(tester);
    _addTwo(container);
    await tester.pump();
    // Tab onto the first remove button, then Escape.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(container.read(traceOverlayProvider).isEmpty, isTrue);
    expect(find.byKey(const ValueKey<String>('traceLegend')), findsNothing);
  });

  test('Escape is bound to Clear Selection / Overlay, which clears every '
      'trace', () {
    final escape = defaultBindings()[NetcruxAction.clearOverlay];
    expect(escape, isA<SingleActivator>());
    expect(
      (escape! as SingleActivator).trigger,
      LogicalKeyboardKey.escape,
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    _addTwo(container);
    expect(container.read(traceOverlayProvider).layers, hasLength(2));
    clearSchematicPaint(container.read);
    expect(container.read(traceOverlayProvider), TraceOverlay.empty);
  });
}
