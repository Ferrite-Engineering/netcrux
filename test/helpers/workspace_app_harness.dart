// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crux_cxp_ui/crux_cxp_ui.dart' show cruxCxpRuntimeProvider;
import 'package:crux_material/crux_material.dart';
import 'package:crux_settings/crux_settings.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/app.dart';
import 'package:netcrux/core/cli/cli_launch_intent.dart';
import 'package:netcrux/core/cli/cli_launch_intent_provider.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/workspace/netcrux_tab_payload.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/workspace/services/active_tab_navigator.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/settings/netcrux_settings_codec.dart';
import 'package:netcrux/services/workspace/netcrux_pane_overrides.dart';
import 'package:netcrux/services/workspace/netcrux_tab_overrides.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_codec.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';
import 'package:netcrux/services/workspace/tab_container_manager_holder.dart';
import 'package:netcrux/services/yosys/yosys_availability_provider.dart';
import 'package:netcrux/shared/widgets/workspace_managers_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_boot_overrides.dart';

/// Lays every cell out in a row without the layout engine, whose native
/// library a widget test need not have built, and whose real isolate would
/// outlive the test.
class RowLayoutService extends ElkLayoutService {
  @override
  Future<NetlistLayout> layout(
    Module module, {
    CellSymbolGeometries symbols = CellSymbolGeometries.none,
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    ElkSubgraph? only,
    FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
  }) async {
    final names = <String>[
      for (final name in module.cells.keys)
        if (only == null || only.cellIds.contains(name)) name,
    ];
    return NetlistLayout(
      nodes: <NodePosition>[
        for (final (i, name) in names.indexed)
          NodePosition(
            id: name,
            bounds: BoundingBox(
              x: 40 + i * 120.0,
              y: 40,
              width: 80,
              height: 40,
            ),
          ),
      ],
      edges: const <EdgeRoute>[],
      bounds: BoundingBox(
        x: 0,
        y: 0,
        width: 80 + names.length * 120.0,
        height: 120,
      ),
    );
  }
}

/// The real `NetcruxApp`, booted the way `bootstrap()` wires it, for tests
/// that drive a launch path end to end and read what landed in the tab.
class WorkspaceAppHarness {
  WorkspaceAppHarness._(this.root, this.tabs, this.app);

  /// The root container.
  final ProviderContainer root;

  /// The per-tab container manager.
  final TabContainerManager tabs;

  /// The root widget, as `bootstrap()` hands it to `runApp`.
  final Widget app;

  /// The active tab's container. Fails the test when no tab is open.
  ProviderContainer get activeTab {
    final id = root.read(netcruxWorkspaceProvider).value?.activeTabId;
    expect(id, isNotNull, reason: 'a tab must have been opened');
    return tabs.containerFor(id!);
  }

  /// Boots the app with [intent] as the launch intent. [overrides] spread
  /// last, so they win. The workspace saved in [workspaceDirectory] is
  /// restored when one is given; otherwise nothing is. No CXP server starts,
  /// layout is [RowLayoutService], and Yosys is reported missing unless an
  /// override says otherwise. [preferences] seeds the mock
  /// `SharedPreferences`; pass [kEulaAcceptedPrefs] in it for a test that taps
  /// through the app, or the agreement's barrier swallows the taps.
  /// [sourcePollInterval] is the source files' poll (see
  /// `sourceFilePollIntervalProvider`); off unless a test is about reloading.
  static Future<WorkspaceAppHarness> boot(
    WidgetTester tester, {
    CliLaunchIntent intent = const CliLaunchIntent.empty(),
    List<Override> overrides = const <Override>[],
    Directory? workspaceDirectory,
    Map<String, Object> preferences = const <String, Object>{},
    Duration? sourcePollInterval,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = await create(
      intent: intent,
      overrides: overrides,
      workspaceDirectory: workspaceDirectory,
      preferences: preferences,
      sourcePollInterval: sourcePollInterval,
    );
    await tester.pumpWidget(harness.app);
    await settle(tester);
    if (workspaceDirectory != null) {
      // The restore and each restored tab's hydration are asynchronous, and a
      // fixed number of frames is not enough under a loaded full-suite run:
      // wait for the state itself.
      await settleUntil(
        tester,
        () => restoredWorkspaceSettled(harness.root, harness.tabs),
        reason: 'the workspace restored from ${workspaceDirectory.path}',
      );
    }
    return harness;
  }

  /// Wires the root container and the workspace managers as [boot] does and
  /// returns them with the root widget, without mounting it: for a test that
  /// mounts the widget its own way. The parameters are [boot]'s.
  static Future<WorkspaceAppHarness> create({
    CliLaunchIntent intent = const CliLaunchIntent.empty(),
    List<Override> overrides = const <Override>[],
    Directory? workspaceDirectory,
    Map<String, Object> preferences = const <String, Object>{},
    Duration? sourcePollInterval,
  }) async {
    SharedPreferences.setMockInitialValues(preferences);
    final prefs = await SharedPreferences.getInstance();
    final root = ProviderContainer(
      overrides: <Override>[
        ...netcruxAppTestOverrides(sourcePollInterval: sourcePollInterval),
        cliLaunchIntentProvider.overrideWithValue(intent),
        // No CXP runtime: a real one binds a socket and writes a discovery
        // manifest.
        cruxCxpRuntimeProvider.overrideWith((_) async => null),
        settingsServiceProvider.overrideWithValue(
          SettingsService<AppSettings>(
            const NetcruxSettingsCodec(),
            prefsOverride: prefs,
          ),
        ),
        netcruxWorkspaceProvider.overrideWith(
          () => NetcruxWorkspaceNotifier(
            service: WorkspaceService<NetcruxTabPayload>(
              codec: const NetcruxWorkspaceCodec(),
              directoryFactory: () async =>
                  workspaceDirectory ??
                  Directory.systemTemp.createTempSync('netcrux_harness_ws_'),
              logger: (_) {},
            ),
            autoSaveDebounce: const Duration(milliseconds: 50),
            // Restores exactly when the test supplied a workspace to restore.
            restoreGate: () async => workspaceDirectory != null,
          ),
        ),
        yosysAvailabilityProvider.overrideWith(
          (ref) async => const YosysAvailability.notFound(reason: 'test stub'),
        ),
        elkLayoutServiceProvider.overrideWithValue(RowLayoutService()),
        ...overrides,
      ],
    );
    addTearDown(root.dispose);
    final tabs = TabContainerManager(
      rootContainer: root,
      overridesFactory: netcruxTabOverridesFactory,
    );
    addTearDown(tabs.dispose);
    final panes = PaneContainerManager(
      rootContainer: root,
      overridesFactory: netcruxPaneOverridesFactory,
    );
    addTearDown(panes.dispose);
    root.read(tabContainerManagerHolderProvider).manager = tabs;
    root.read(netcruxWorkspaceProvider.notifier)
      ..addScopeReconciler(root.read(tabNavigatorsProvider))
      ..addScopeReconciler(tabs)
      ..addScopeReconciler(panes);

    return WorkspaceAppHarness._(
      root,
      tabs,
      UncontrolledProviderScope(
        container: root,
        child: WorkspaceManagersScope(
          tabContainerManager: tabs,
          paneContainerManager: panes,
          child: const NetcruxApp(),
        ),
      ),
    );
  }

  /// Whether the workspace has loaded and, when it restored tabs, one of them
  /// is active and every tab whose payload names sources has its design in
  /// its own container (the launch path's hydration has reached it).
  static bool restoredWorkspaceSettled(
    ProviderContainer root,
    TabContainerManager tabs,
  ) {
    final ws = root.read(netcruxWorkspaceProvider).value;
    if (ws == null) return false;
    if (ws.tabs.isEmpty) return true;
    if (ws.activeTabId == null) return false;
    for (final tab in ws.tabs) {
      if (tab.payload.sourceFiles.isEmpty) continue;
      if (!tabs.hasContainerFor(tab.id)) return false;
      final project = tabs.containerFor(tab.id).read(currentProjectProvider);
      if (project.sourceFiles.isEmpty) return false;
    }
    return true;
  }

  /// Lets post-frame launch handlers run their real file reads to completion.
  static Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Alternates real time and frames, as [settle] does, until [done] answers
  /// true. Fails the test with [reason] when [timeout] of real time passes
  /// first, so a wait that never ends reads as what it was waiting for.
  static Future<void> settleUntil(
    WidgetTester tester,
    bool Function() done, {
    Duration timeout = const Duration(seconds: 10),
    String reason = 'the awaited state',
  }) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > timeout) {
        fail('Timed out after $timeout waiting for $reason.');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Unmounts the app and runs out the snackbar and autosave timers it left,
  /// which the test binding otherwise reports as pending.
  static Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
  }
}
