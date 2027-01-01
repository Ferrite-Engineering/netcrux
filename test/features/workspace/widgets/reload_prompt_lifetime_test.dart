// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/services/file_open/incoming_document_service.dart';
import 'package:netcrux/services/file_open/incoming_document_service_provider.dart';
import 'package:netcrux/services/reload/source_file_watcher_provider.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/app_boot_overrides.dart';
import '../../../helpers/delete_temp_dir.dart';
import '../../../helpers/workspace_app_harness.dart';

/// How long the Reload banner stays up. It is the one banner of the window's
/// messenger, raised by whichever tab saw its source change, and it asks about
/// that tab: it goes when the question is answered another way, when that tab
/// closes and when focus moves off it, and never takes another tab's banner
/// with it.
void main() {
  late Directory dir;
  late StreamController<String> documents;
  setUp(() {
    dir = Directory(
      Directory.systemTemp
          .createTempSync('netcrux_reload_prompt_')
          .resolveSymbolicLinksSync(),
    );
    documents = StreamController<String>();
  });
  tearDown(() async {
    unawaited(documents.close());
    await deleteTempDir(dir);
  });
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  String writeProject(String name) {
    final path = p.join(dir.path, '$name.netcrux-project');
    File(path).writeAsStringSync(
      jsonEncode(<String, Object?>{
        'version': 1,
        'sourceFiles': <String>['rtl/$name.v'],
        'topModule': name,
      }),
    );
    return path;
  }

  /// Two tabs, `alpha` then `beta`; `beta` is the active one.
  Future<(WorkspaceAppHarness, TabId, TabId)> bootTwoTabs(
    WidgetTester tester,
  ) async {
    final h = await WorkspaceAppHarness.boot(
      tester,
      preferences: kEulaAcceptedPrefs,
      overrides: <Override>[
        incomingDocumentServiceProvider.overrideWithValue(
          _Deliveries(documents.stream),
        ),
      ],
    );
    documents.add(writeProject('alpha'));
    await WorkspaceAppHarness.settleUntil(
      tester,
      () => h.root.read(netcruxWorkspaceProvider).value!.tabs.length == 1,
      reason: 'the first tab',
    );
    documents.add(writeProject('beta'));
    await WorkspaceAppHarness.settleUntil(
      tester,
      () => h.root.read(netcruxWorkspaceProvider).value!.tabs.length == 2,
      reason: 'the second tab',
    );
    final tabs = h.root.read(netcruxWorkspaceProvider).value!.tabs;
    await WorkspaceAppHarness.settleUntil(
      tester,
      () => tabs.every(
        (t) => !h.tabs.containerFor(t.id).read(loadedNetlistProvider).isLoading,
      ),
      reason: 'both elaborations to settle',
    );
    return (h, tabs[0].id, tabs[1].id);
  }

  /// The watcher saw [count] of [tab]'s source files change.
  Future<void> change(
    WidgetTester tester,
    WorkspaceAppHarness h,
    TabId tab, {
    int count = 1,
  }) async {
    h.tabs
        .containerFor(tab)
        .read(sourceReloadEventsProvider.notifier)
        .publish(count);
    await frames(tester);
  }

  final banner = find.byKey(kCruxReloadPromptKey);

  /// The banner's text for [count] changed files (app_en.arb's
  /// `fileChangedSnackbar`), which says whose banner is up when two tabs'
  /// changes differ in count.
  Finder saying(int count) => find.descendant(
    of: banner,
    matching: find.text(
      count == 1 ? '1 source file changed.' : '$count source files changed.',
    ),
  );

  testWidgets('a source change raises the banner', (tester) async {
    final (h, _, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('goes when the netlist is loaded by another route', (
    tester,
  ) async {
    final (h, _, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);

    // A reload that did not come from the banner: a project reload or open.
    h.tabs.containerFor(beta).invalidate(loadedNetlistProvider);
    await WorkspaceAppHarness.settleUntil(
      tester,
      () => banner.evaluate().isEmpty,
      reason: 'the banner to go after the reload',
    );
    expect(banner, findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('goes when its tab closes', (tester) async {
    final (h, _, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);

    await h.root.read(netcruxWorkspaceProvider.notifier).closeTab(beta);
    await frames(tester);
    expect(banner, findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('goes when focus moves to another tab', (tester) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);

    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(alpha);
    await frames(tester);
    expect(banner, findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets("closing another tab leaves this tab's banner up", (
    tester,
  ) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);

    await h.root.read(netcruxWorkspaceProvider.notifier).closeTab(alpha);
    await frames(tester);
    expect(banner, findsOneWidget);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('a change in a background tab waits for that tab to come '
      'forward', (tester) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, alpha);
    expect(banner, findsNothing);

    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(alpha);
    await frames(tester);
    expect(banner, findsOneWidget);
    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(beta);
    await frames(tester);
    expect(banner, findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('a change made while another tab holds the banner is asked '
      'about when its tab comes forward', (tester) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(saying(1), findsOneWidget);
    await change(tester, h, alpha, count: 2);
    expect(saying(1), findsOneWidget);

    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(alpha);
    await frames(tester);
    expect(saying(2), findsOneWidget);
    // It is alpha's now: closing alpha takes it down, and beta, in front
    // again, asks its own unanswered question once more.
    await h.root.read(netcruxWorkspaceProvider.notifier).closeTab(alpha);
    await frames(tester);
    expect(saying(2), findsNothing);
    expect(saying(1), findsOneWidget);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('a banner left unanswered comes back when its tab comes '
      'forward again', (tester) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);

    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(alpha);
    await frames(tester);
    expect(banner, findsNothing);
    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(beta);
    await frames(tester);
    expect(banner, findsOneWidget);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('a banner answered with Ignore stays answered when its tab '
      'comes forward again', (tester) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    tester
        .widget<CruxButton>(find.byKey(kCruxReloadPromptIgnoreKey))
        .onPressed!();
    await frames(tester);
    expect(banner, findsNothing);

    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(alpha);
    await frames(tester);
    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(beta);
    await frames(tester);
    expect(banner, findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('a banner answered by a load stays answered when its tab '
      'comes forward again', (tester) async {
    final (h, alpha, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    expect(banner, findsOneWidget);
    h.tabs.containerFor(beta).invalidate(loadedNetlistProvider);
    await WorkspaceAppHarness.settleUntil(
      tester,
      () => banner.evaluate().isEmpty,
      reason: 'the banner to go after the reload',
    );

    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(alpha);
    await frames(tester);
    await h.root.read(netcruxWorkspaceProvider.notifier).setActiveTab(beta);
    await frames(tester);
    expect(banner, findsNothing);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);

  testWidgets('Ignore closes it and the next change raises it again', (
    tester,
  ) async {
    final (h, _, beta) = await bootTwoTabs(tester);
    await change(tester, h, beta);
    // Pressed through its handler: the app's window chrome sits over the
    // banner's corner in this harness, which a pointer would hit instead.
    tester
        .widget<CruxButton>(find.byKey(kCruxReloadPromptIgnoreKey))
        .onPressed!();
    await frames(tester);
    expect(banner, findsNothing);

    await change(tester, h, beta);
    expect(banner, findsOneWidget);
    await WorkspaceAppHarness.unmount(tester);
  }, variant: macOS);
}

class _Deliveries extends IncomingDocumentService {
  _Deliveries(this._documents) : super(isSupported: _always);

  final Stream<String> _documents;

  @override
  Stream<String> get documents => _documents;
}

bool _always() => true;

/// Runs the banner's slide in or out to its end.
Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
