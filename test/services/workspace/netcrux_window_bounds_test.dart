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

  group('a launch that did not restore', () {
    const resized = WindowBounds(width: 1000, height: 700);

    /// The previous session: one tab and [bounds]. Returns the document.
    Future<String> previousSession() async {
      final first = launch();
      final notifier = first.read(netcruxWorkspaceProvider.notifier);
      await first.read(netcruxWorkspaceProvider.future);
      await notifier.openTab(
        displayName: 'cpu',
        payload: const NetcruxTabPayload(sourceFiles: ['/d/cpu.v']),
      );
      await notifier.setWindowBounds(bounds);
      await notifier.flushPendingSave();
      return File('${tmp.path}/workspace.json').readAsStringSync();
    }

    /// "Restore tabs on launch" off, with the window persister's recorder
    /// writing through setWindowBounds, as `lib/app.dart` wires it.
    Future<(NetcruxWorkspaceNotifier, WindowGeometryRecorder, List<int>)>
    preservedLaunch(WindowBounds Function() window) async {
      final c = launch(restore: false);
      final notifier = c.read(netcruxWorkspaceProvider.notifier);
      await c.read(netcruxWorkspaceProvider.future);
      final writes = <int>[0];
      final recorder = WindowGeometryRecorder(
        read: () async => window(),
        write: (b) async {
          await notifier.setWindowBounds(b);
          writes[0]++;
        },
        debounce: const Duration(milliseconds: 1),
      );
      addTearDown(recorder.dispose);
      return (notifier, recorder, writes);
    }

    test('keeps the last session on disk through a resize', () async {
      final kept = await previousSession();
      var window = bounds;
      final (notifier, recorder, writes) = await preservedLaunch(
        () => window,
      );

      window = resized;
      recorder.schedule();
      await waitFor(() => writes[0] == 1, reason: 'the debounced write');
      await notifier.flushPendingSave();
      expect(File('${tmp.path}/workspace.json').readAsStringSync(), kept);
      expect(notifier.preservesPreviousSession, isTrue);
    });

    test('a resize recorded before the first change reaches the disk with '
        'it, and the close-time write keeps it', () async {
      await previousSession();
      var window = bounds;
      final (notifier, recorder, writes) = await preservedLaunch(
        () => window,
      );

      window = resized;
      recorder.schedule();
      await waitFor(() => writes[0] == 1, reason: 'the debounced write');

      // The user opens a file: a new session. Nothing calls setWindowBounds
      // again until the window closes.
      await notifier.openTab(
        displayName: 'alu',
        payload: const NetcruxTabPayload(sourceFiles: ['/d/alu.v']),
      );
      await notifier.flushPendingSave();
      expect(await peek(), resized, reason: 'saved with the first change');

      await recorder.flush();
      await notifier.flushPendingSave();
      expect(await peek(), resized);
    });

    test(
      'with no resize, the first change keeps the previous geometry',
      () async {
        await previousSession();
        final (notifier, _, _) = await preservedLaunch(() => bounds);

        await notifier.openTab(
          displayName: 'alu',
          payload: const NetcruxTabPayload(sourceFiles: ['/d/alu.v']),
        );
        await notifier.flushPendingSave();
        expect(await peek(), bounds);
      },
    );
  });
}
