// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crux_window_chrome/crux_window_chrome.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/workspace/netcrux_tab_payload.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_codec.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';

import '../../helpers/telemetry_test_overrides.dart';
import '../../helpers/wait_for.dart';

/// NetCrux remembers its window's size and place on Windows and Linux: the
/// geometry persister calls `setWindowBounds`, and the next launch reads it
/// back with `peekPersistedWindowBounds` before the first frame. The shared
/// half (the peek, the display fitting, the debounce, the platform gate) is
/// tested in `crux_window_chrome`; this pins NetCrux's half, that the two
/// agree on the file and that a launch which kept the last session on disk
/// keeps it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('netcrux_window_bounds_');
  });

  tearDown(() => bestEffortDeleteTempDir(tmp));

  ProviderContainer launch({bool restore = true}) {
    final dir = tmp;
    final container = ProviderContainer(
      overrides: [
        ...netcruxTelemetryTestOverrides(),
        netcruxWorkspaceProvider.overrideWith(
          () => NetcruxWorkspaceNotifier(
            service: WorkspaceService<NetcruxTabPayload>(
              codec: const NetcruxWorkspaceCodec(),
              directoryFactory: () async => dir,
              logger: (_) {},
            ),
            autoSaveDebounce: Duration.zero,
            restoreGate: () async => restore,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<WindowBounds?> peek() =>
      peekPersistedWindowBounds(directoryFactory: () async => tmp);

  const bounds = WindowBounds(
    left: 1930,
    top: 40,
    width: 1500,
    height: 920,
    maximized: true,
  );

  test('the launch-time peek reads back what setWindowBounds saved', () async {
    final c = launch();
    final notifier = c.read(netcruxWorkspaceProvider.notifier);
    await c.read(netcruxWorkspaceProvider.future);

    await notifier.setWindowBounds(bounds);
    await notifier.flushPendingSave();

    expect(await peek(), bounds);
  });

  test('recording the geometry keeps the tabs and a later call wins', () async {
    final c = launch();
    final notifier = c.read(netcruxWorkspaceProvider.notifier);
    await c.read(netcruxWorkspaceProvider.future);
    await notifier.openTab(
      displayName: 'cpu',
      payload: const NetcruxTabPayload(sourceFiles: ['/d/cpu.v']),
    );

    await notifier.setWindowBounds(const WindowBounds(width: 900, height: 600));
    await notifier.setWindowBounds(bounds);
    await notifier.flushPendingSave();

    final ws = c.read(netcruxWorkspaceProvider).requireValue;
    expect(ws.tabs.single.payload.sourceFiles, ['/d/cpu.v']);
    expect(windowBoundsFromExtras(ws.extras), bounds);
    expect(await peek(), bounds);
  });

  test(
    'a launch that did not restore keeps the last session on disk through '
    'a resize, and records the geometry once the user changes something',
    () async {
      // The previous session.
      final first = launch();
      final firstNotifier = first.read(netcruxWorkspaceProvider.notifier);
      await first.read(netcruxWorkspaceProvider.future);
      await firstNotifier.openTab(
        displayName: 'cpu',
        payload: const NetcruxTabPayload(sourceFiles: ['/d/cpu.v']),
      );
      await firstNotifier.setWindowBounds(bounds);
      await firstNotifier.flushPendingSave();
      final file = File('${tmp.path}/workspace.json');
      final kept = file.readAsStringSync();

      // "Restore tabs on launch" off: the resize must not replace it.
      final second = launch(restore: false);
      final notifier = second.read(netcruxWorkspaceProvider.notifier);
      await second.read(netcruxWorkspaceProvider.future);
      await notifier.setWindowBounds(
        const WindowBounds(width: 1000, height: 700),
      );
      await notifier.flushPendingSave();
      expect(file.readAsStringSync(), kept);
      expect(await peek(), bounds);

      // The user opens a file: a new session, and the geometry follows it.
      await notifier.openTab(
        displayName: 'alu',
        payload: const NetcruxTabPayload(sourceFiles: ['/d/alu.v']),
      );
      await notifier.setWindowBounds(
        const WindowBounds(width: 1000, height: 700),
      );
      await notifier.flushPendingSave();
      expect(await peek(), const WindowBounds(width: 1000, height: 700));
    },
  );
}
