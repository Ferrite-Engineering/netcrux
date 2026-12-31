// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_telemetry/crux_telemetry.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/workspace/netcrux_tab_payload.dart';
import 'package:netcrux/features/workspace/widgets/pane_trailing_actions.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';

import '../../../helpers/app_boot_overrides.dart';
import '../../../helpers/delete_temp_dir.dart';
import '../../../helpers/workspace_app_harness.dart';

/// The tab bar's Split Pane Right button, the resizable divider between the two
/// panes it makes, and the ratio the divider leaves in the saved workspace.
void main() {
  late Directory dir;
  setUp(
    () => dir = Directory(
      Directory.systemTemp
          .createTempSync('netcrux_split_pane_')
          .resolveSymbolicLinksSync(),
    ),
  );
  tearDown(() => deleteTempDir(dir));

  const splitter = ValueKey<String>('paneSplitter');

  Future<WorkspaceAppHarness> boot(
    WidgetTester tester, {
    Directory? workspaceDirectory,
  }) => WorkspaceAppHarness.boot(
    tester,
    preferences: const <String, Object>{
      ...kEulaAcceptedPrefs,
      kTelemetryConsentKey: 'disabled',
    },
    workspaceDirectory: workspaceDirectory,
  );

  Future<void> openTab(
    WidgetTester tester,
    WorkspaceAppHarness h,
    String name,
  ) async {
    await tester.runAsync(
      () => h.root
          .read(netcruxWorkspaceProvider.notifier)
          .openTab(
            displayName: name,
            payload: NetcruxTabPayload.empty,
          ),
    );
    await WorkspaceAppHarness.settle(tester);
  }

  Workspace<NetcruxTabPayload> workspace(WorkspaceAppHarness h) =>
      h.root.read(netcruxWorkspaceProvider).requireValue;

  testWidgets('the split button appears with a second tab in the one pane, '
      'and carries the action name and its shortcut', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.json');
    expect(find.byKey(kTabBarSplitPaneRightButtonKey), findsNothing);

    await openTab(tester, h, 'b.json');
    final button = find.byKey(kTabBarSplitPaneRightButtonKey);
    expect(button, findsOneWidget);
    final label = L10N.of(tester.element(find.byType(Scaffold).first));
    final tooltip = tester.widget<CruxIconButton>(button).tooltip;
    expect(tooltip, startsWith(label.actionSplitPaneRight));
    expect(tooltip, contains('('));
    await WorkspaceAppHarness.unmount(tester);
  });

  testWidgets('tapping it makes a second pane, and the button goes with the '
      'single pane', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.json');
    await openTab(tester, h, 'b.json');
    expect(workspace(h).panes, hasLength(1));

    await tester.tap(find.byKey(kTabBarSplitPaneRightButtonKey));
    await WorkspaceAppHarness.settle(tester);

    final ws = workspace(h);
    expect(ws.panes, hasLength(2));
    expect(
      ws.panes.map((p) => ws.tabsForPane(p.id).length),
      everyElement(1),
      reason: 'no pane is left empty',
    );
    expect(find.byKey(splitter), findsOneWidget);
    expect(find.byKey(kTabBarSplitPaneRightButtonKey), findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  });

  testWidgets('dragging the divider resizes the panes and stores the ratio '
      'when the drag ends', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.json');
    await openTab(tester, h, 'b.json');
    await tester.tap(find.byKey(kTabBarSplitPaneRightButtonKey));
    await WorkspaceAppHarness.settle(tester);
    expect(workspace(h).splitFraction, isNull);

    final before = tester.getCenter(find.byKey(splitter)).dx;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(splitter)),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pump(kDoubleTapTimeout);
    await WorkspaceAppHarness.settle(tester);

    final after = tester.getCenter(find.byKey(splitter)).dx;
    expect(after, lessThan(before - 200));
    final stored = workspace(h).splitFraction;
    expect(stored, isNotNull);
    expect(stored, lessThan(0.5));
    await WorkspaceAppHarness.unmount(tester);
  });

  testWidgets('the ratio is in the saved workspace and a relaunch restores '
      'it', (tester) async {
    final wsDir = Directory(
      '${dir.path}${Platform.pathSeparator}ws',
    )..createSync();
    final first = await boot(tester, workspaceDirectory: wsDir);
    await openTab(tester, first, 'a.json');
    await openTab(tester, first, 'b.json');
    await tester.tap(find.byKey(kTabBarSplitPaneRightButtonKey));
    await WorkspaceAppHarness.settle(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(splitter)),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pump(kDoubleTapTimeout);
    await WorkspaceAppHarness.settle(tester);
    final stored = workspace(first).splitFraction;
    expect(stored, isNotNull);
    expect(stored, greaterThan(0.5));
    // The autosave is debounced: write what is pending and wait for the write
    // in flight, so the file is read once the save has finished.
    await WorkspaceAppHarness.settleUntil(tester, () {
      unawaited(
        first.root.read(netcruxWorkspaceProvider.notifier).flushPendingSave(),
      );
      final file = File('${wsDir.path}${Platform.pathSeparator}workspace.json');
      if (!file.existsSync()) return false;
      final saved = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      return saved['splitFraction'] != null;
    }, reason: 'the saved workspace to hold the split ratio');
    await WorkspaceAppHarness.unmount(tester);

    final file = File('${wsDir.path}${Platform.pathSeparator}workspace.json');
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(json['splitFraction'], closeTo(stored!, 1e-9));

    final second = await boot(tester, workspaceDirectory: wsDir);
    expect(workspace(second).panes, hasLength(2));
    expect(workspace(second).splitFraction, closeTo(stored, 1e-9));
    await WorkspaceAppHarness.unmount(tester);
  });
}
