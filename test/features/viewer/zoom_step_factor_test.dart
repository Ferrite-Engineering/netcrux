// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Zoom In and Zoom Out step by one factor wherever the command comes from:
// the canvas's own keys (Cmd/Ctrl and minus or plus, bare - and =) and the
// View menu, the toolbar, the palette and the global shortcuts, which all
// run through WorkspaceActionDispatcher. They used to step 1.15x and 1.25x.

@TestOn('vm')
library;

import 'dart:io';

import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/domain/models/workspace/netcrux_tab_payload.dart';
import 'package:netcrux/features/viewer/providers/viewport_transform_notifier.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/features/viewer/widgets/schematic_gesture_handler.dart';
import 'package:netcrux/features/workspace/services/workspace_action_dispatcher.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/remote/cxp/netcrux_cxp_binding.dart';
import 'package:netcrux/services/workspace/netcrux_pane_overrides.dart';
import 'package:netcrux/services/workspace/netcrux_tab_overrides.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_codec.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';
import 'package:netcrux/shared/widgets/workspace_managers_scope.dart';

import '../../helpers/telemetry_test_overrides.dart';

/// The zoom a search reveal lands at in the issue's steps (150%).
const _start = ViewportTransform(zoom: 1.5, offset: Offset.zero);

typedef _Rig = ({
  WorkspaceActionDispatcher dispatcher,
  BuildContext context,
  ProviderContainer tab,
});

/// A workspace with one open tab and a dispatcher built over a live
/// [WidgetRef], the way the workspace screen builds it.
Future<_Rig> _pumpDispatcher(WidgetTester tester) async {
  final root = ProviderContainer(
    overrides: <Override>[
      ...netcruxTelemetryTestOverrides(),
      cruxCxpProductBindingProvider.overrideWithValue(kNetcruxCxpBinding),
      cruxCxpTransportAvailableProvider.overrideWithValue(false),
      netcruxWorkspaceProvider.overrideWith(
        () => NetcruxWorkspaceNotifier(
          service: WorkspaceService<NetcruxTabPayload>(
            codec: const NetcruxWorkspaceCodec(),
            directoryFactory: () async =>
                Directory.systemTemp.createTempSync('nc_zoom_step_'),
            logger: (_) {},
          ),
          autoSaveDebounce: Duration.zero,
          restoreGate: () async => false,
        ),
      ),
    ],
  );
  addTearDown(() => tester.pump(const Duration(seconds: 10)));
  final tabs = TabContainerManager(
    rootContainer: root,
    overridesFactory: netcruxTabOverridesFactory,
  );
  final panes = PaneContainerManager(
    rootContainer: root,
    overridesFactory: netcruxPaneOverridesFactory,
  );
  addTearDown(() {
    tabs.dispose();
    panes.dispose();
    root.dispose();
  });
  await root.read(netcruxWorkspaceProvider.future);
  await root
      .read(netcruxWorkspaceProvider.notifier)
      .openTab(
        displayName: 'top',
        payload: const NetcruxTabPayload(
          sourceFiles: <String>[],
          topModule: 'top',
        ),
      );
  final tab = tabs.containerFor(
    root.read(netcruxWorkspaceProvider).value!.activeTabId!,
  );

  late WorkspaceActionDispatcher dispatcher;
  late BuildContext hostContext;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: root,
      child: WorkspaceManagersScope(
        tabContainerManager: tabs,
        paneContainerManager: panes,
        child: MaterialApp(
          localizationsDelegates: L10N.localizationsDelegates,
          supportedLocales: L10N.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                hostContext = context;
                dispatcher = WorkspaceActionDispatcher(
                  ref: ref,
                  openProject: () async {},
                  openSourceFiles: () async {},
                  openNetlistJson: () async {},
                  openWorkspaceFlow: () async {},
                  openDesignByPath: (_) async {},
                );
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (dispatcher: dispatcher, context: hostContext, tab: tab);
}

/// The canvas alone, focused, so its own key handler takes the keys.
Future<ProviderContainer> _pumpCanvas(WidgetTester tester) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: const Size(400, 300),
              child: const SchematicGestureHandler(
                child: ColoredBox(color: Color(0xFF202024)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  container.read(viewportTransformProvider.notifier).restore(_start);
  await tester.pump();
  return container;
}

LogicalKeyboardKey get _primaryModifier =>
    defaultTargetPlatform == TargetPlatform.macOS
    ? LogicalKeyboardKey.metaLeft
    : LogicalKeyboardKey.controlLeft;

Future<void> _chord(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(_primaryModifier);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(_primaryModifier);
  await tester.pump();
}

void main() {
  test('one step is 1.25x, the step the menu and toolbar always used', () {
    // The issue: the menu and toolbar stepped 1.25x and the canvas keys
    // 1.15x, too small to travel a large core. 1.25 is the one kept.
    expect(kZoomStepFactor, 1.25);
    expect(SchematicGestureHandler.keyboardZoomFactor, kZoomStepFactor);
    // Both steps stay inside the clamp from the start zoom, so the ratio
    // the tests below check is the step itself.
    expect(
      SchematicViewportLimits.clampZoom(_start.zoom * kZoomStepFactor),
      _start.zoom * kZoomStepFactor,
    );
    expect(
      SchematicViewportLimits.clampZoom(_start.zoom / kZoomStepFactor),
      _start.zoom / kZoomStepFactor,
    );
  });

  group('the canvas keys step by the one factor', () {
    testWidgets('Cmd/Ctrl+minus zooms out one step', (tester) async {
      final container = await _pumpCanvas(tester);
      await _chord(tester, LogicalKeyboardKey.minus);
      expect(
        container.read(viewportTransformProvider).zoom,
        closeTo(_start.zoom / kZoomStepFactor, 1e-12),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cmd/Ctrl+equal zooms in one step', (tester) async {
      final container = await _pumpCanvas(tester);
      await _chord(tester, LogicalKeyboardKey.equal);
      expect(
        container.read(viewportTransformProvider).zoom,
        closeTo(_start.zoom * kZoomStepFactor, 1e-12),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('bare - zooms out one step', (tester) async {
      final container = await _pumpCanvas(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.minus);
      await tester.pump();
      expect(
        container.read(viewportTransformProvider).zoom,
        closeTo(_start.zoom / kZoomStepFactor, 1e-12),
      );
    });
  });

  group('the menu, toolbar and palette step by the same factor', () {
    testWidgets('Zoom Out', (tester) async {
      final rig = await _pumpDispatcher(tester);
      rig.tab.read(viewportTransformProvider.notifier).restore(_start);
      rig.dispatcher.dispatch(rig.context, NetcruxAction.zoomOut);
      await tester.pump();
      expect(
        rig.tab.read(viewportTransformProvider).zoom,
        closeTo(_start.zoom / kZoomStepFactor, 1e-12),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Zoom In', (tester) async {
      final rig = await _pumpDispatcher(tester);
      rig.tab.read(viewportTransformProvider.notifier).restore(_start);
      rig.dispatcher.dispatch(rig.context, NetcruxAction.zoomIn);
      await tester.pump();
      expect(
        rig.tab.read(viewportTransformProvider).zoom,
        closeTo(_start.zoom * kZoomStepFactor, 1e-12),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
