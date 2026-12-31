// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:crux_telemetry/crux_telemetry.dart'
    show telemetryConsentPromptVisibleProvider;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/web/web_launch_params.dart';
import 'package:netcrux/core/web/web_launch_params_provider.dart';
import 'package:netcrux/services/yosys/prebuilt_netlist_loader.dart';
import 'package:netcrux/services/yosys/prebuilt_netlist_loader_provider.dart';

import 'helpers/workspace_app_harness.dart';

/// The browser's startup order, which a widget test's `pumpWidget` hides.
///
/// In a browser `runApp` builds the root widget in one task and lays it out
/// in a later one. In between, the focus manager applies the first autofocus
/// in a microtask; the `View` then asks the browser to focus the page, and the
/// browser answers at once with a forward view-focus event. `View` handles it
/// by sorting the focus nodes of each traversal group in the window into
/// reading order, which measures every member of a group with two or more
/// members, and none of them has been laid out yet.
///
/// The 2.0.0 web build logged "RenderBox was not laid out" at startup this
/// way: the router's navigator had its own traversal group outside the
/// framework's navigator focus scope, so it sat in the app's traversal group
/// as a member to be measured, and its `Overlay` was measured before its
/// first layout. The app shell as built at launch must give that sort
/// nothing unlaid to measure, so the test builds the tree without laying it
/// out and delivers the event the browser would.
///
/// The shell is the one a desktop browser on a Mac builds: macOS as the
/// platform, so neither the frameless window frame nor the in-window menu
/// bar mounts (a browser has neither), and the browser build's providers
/// (no HDL elaboration, netlists fetched by URL). Each case runs with the
/// first-launch telemetry disclosure down and up, and once more with a
/// `?json=` launch.
///
/// What goes red: a traversal group around the routed content, outside the
/// navigator's focus scope (the 2.0.0 shape), fails every case. The sort
/// adds a group's own node to its parent group whatever its focusability, so
/// the modal gate's `ExcludeFocus` under the disclosure does not keep it out.
/// A plain focusable node there fails only the disclosure-down cases, since
/// `ExcludeFocus` does keep a plain node out.
void main() {
  for (final size in const <Size>[Size(1280, 800), Size(375, 700)]) {
    for (final disclosure in const <bool>[false, true]) {
      testWidgets(
        'a view-focus event before the first layout measures nothing '
        'unlaid ($size, disclosure up: $disclosure)',
        (tester) => _replayBrowserStartup(
          tester,
          size: size,
          overrides: <Override>[
            if (disclosure)
              telemetryConsentPromptVisibleProvider.overrideWithValue(true),
          ],
        ),
      );
    }
  }

  testWidgets(
    'a view-focus event before the first layout measures nothing unlaid '
    '(?json= launch)',
    (tester) => _replayBrowserStartup(
      tester,
      size: const Size(1280, 800),
      overrides: <Override>[
        webLaunchParamsProvider.overrideWithValue(
          WebLaunchParams.parse(
            queryString:
                'json=${Uri.encodeComponent('https://example.com/top.json')}',
          ),
        ),
      ],
    ),
  );
}

Future<void> _replayBrowserStartup(
  WidgetTester tester, {
  required Size size,
  required List<Override> overrides,
}) async {
  // A desktop browser on a Mac reports macOS.
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final harness = await WorkspaceAppHarness.create(
    overrides: <Override>[
      // The browser build: no HDL elaboration, and a `?json=` netlist that
      // never arrives (this test is about the first frames, not the load).
      hdlElaborationSupportedProvider.overrideWithValue(false),
      prebuiltNetlistLoaderProvider.overrideWithValue(
        PrebuiltNetlistLoader(
          read: (_) async => throw StateError('not fetched in this test'),
          parseOnIsolate: false,
        ),
      ),
      ...overrides,
    ],
  );

  // Build without layout, as the browser's first task does, then let the
  // focus manager's microtask apply the first autofocus.
  tester.binding.attachRootWidget(
    tester.binding.wrapWithDefaultView(harness.app),
  );
  tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
  await tester.idle();
  final overlay =
      tester.element(find.byType(Overlay).first).renderObject! as RenderBox;
  expect(
    overlay.hasSize,
    isFalse,
    reason: 'the event must arrive before the first layout',
  );

  // The browser's reply to the View's focus request. The measurement fails
  // either out of the call or into FlutterError.onError (the binding reports
  // what an observer throws), so both are collected.
  final errors = <Object>[];
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details.exception);
  try {
    tester.binding.platformDispatcher.onViewFocusChange!(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.focused,
        direction: ViewFocusDirection.forward,
      ),
    );
  } on Object catch (error) {
    errors.add(error);
  } finally {
    FlutterError.onError = previousOnError;
  }
  // The event reached the View, which moved focus into its window (applied
  // by the focus manager's next microtask).
  await tester.idle();
  final primary = FocusManager.instance.primaryFocus;
  final focusPath = <String?>[
    if (primary != null)
      for (final node in <FocusNode>[primary, ...primary.ancestors])
        node.debugLabel,
  ];

  await WorkspaceAppHarness.settle(tester);
  // The `?json=` launch's failed fetch is reported in the tab, not thrown.
  final later = tester.takeException();
  // Unmounted before any expectation, so a failing case leaves no frame
  // callback behind to fail the next one.
  await WorkspaceAppHarness.unmount(tester);

  expect(
    errors.map((e) => e.toString()),
    isNot(contains(contains('was not laid out'))),
  );
  expect(errors, isEmpty);
  expect(focusPath, contains('View Scope'));
  expect(later, isNull);
}
