// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Settings → Engines: the line saying whether the configured Yosys has the
// yosys-slang front end, in each state, against a fake availability service
// (no process is spawned).

import 'dart:async';

import 'package:crux_material/crux_material.dart';
import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/features/settings/widgets/yosys_slang_status_tile.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/yosys/yosys_availability_provider.dart';

import '../../../helpers/fake_slang_availability_service.dart';

/// Stands in for the effective Yosys path, which the real service provider
/// watches.
class _Path extends Notifier<String> {
  @override
  String build() => 'homebrew';

  String get path => state;

  set path(String value) => state = value;
}

final _pathProvider = NotifierProvider<_Path, String>(_Path.new);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Map<String, FakeSlangAvailabilityService> services, {
  Locale locale = const Locale('en'),
}) async {
  final container = ProviderContainer(
    overrides: [
      yosysAvailabilityServiceProvider.overrideWith(
        (ref) => services[ref.watch(_pathProvider)]!,
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10N.localizationsDelegates,
        supportedLocales: L10N.supportedLocales,
        home: const Scaffold(body: YosysSlangStatusTile()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return container;
}

String _text(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(YosysSlangStatusTile.textKey)).data!;

void main() {
  Future<L10N> l10nFor(Locale locale) => L10N.delegate.load(locale);

  testWidgets('present: this Yosys has yosys-slang', (tester) async {
    final l10n = await l10nFor(const Locale('en'));
    await _pump(tester, {
      'homebrew': FakeSlangAvailabilityService(hasSlang: true),
    });
    expect(_text(tester), l10n.settingsYosysSlangPresent);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('absent: this Yosys ran but has no yosys-slang', (tester) async {
    final l10n = await l10nFor(const Locale('en'));
    await _pump(tester, {'homebrew': FakeSlangAvailabilityService()});
    expect(_text(tester), l10n.settingsYosysSlangAbsent);
    expect(_text(tester), contains('OSS CAD Suite'));
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
  });

  testWidgets('probe failed: Yosys did not run, and slang is not asked', (
    tester,
  ) async {
    final l10n = await l10nFor(const Locale('en'));
    final service = FakeSlangAvailabilityService(
      availability: const YosysAvailability.notFound(),
      hasSlang: true,
    );
    await _pump(tester, {'homebrew': service});
    expect(_text(tester), l10n.settingsYosysSlangProbeFailed);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(service.slangProbes, 0);
  });

  testWidgets('checking: until the probe answers', (tester) async {
    final l10n = await l10nFor(const Locale('en'));
    final hold = Completer<void>();
    await _pump(tester, {
      'homebrew': FakeSlangAvailabilityService(
        hasSlang: true,
        hold: hold.future,
      ),
    });
    expect(_text(tester), l10n.settingsYosysSlangChecking);
    hold.complete();
    await tester.pump();
    await tester.pump();
    expect(_text(tester), l10n.settingsYosysSlangPresent);
  });

  testWidgets('a new Yosys path is probed again; the old answer is cached', (
    tester,
  ) async {
    final l10n = await l10nFor(const Locale('en'));
    final homebrew = FakeSlangAvailabilityService();
    final oss = FakeSlangAvailabilityService(hasSlang: true);
    final container = await _pump(tester, {
      'homebrew': homebrew,
      'oss-cad-suite': oss,
    });
    expect(_text(tester), l10n.settingsYosysSlangAbsent);

    container.read(_pathProvider.notifier).path = 'oss-cad-suite';
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(_text(tester), l10n.settingsYosysSlangPresent);
    expect(oss.slangProbes, 1);

    // Rebuilding the tile does not probe again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: L10N.localizationsDelegates,
          supportedLocales: L10N.supportedLocales,
          home: Scaffold(body: YosysSlangStatusTile()),
        ),
      ),
    );
    await tester.pump();
    expect(_text(tester), l10n.settingsYosysSlangPresent);
    expect(oss.slangProbes, 1);
    expect(homebrew.slangProbes, 1);
  });

  group('every shipped locale has the four lines', () {
    for (final locale in L10N.supportedLocales) {
      testWidgets(locale.toLanguageTag(), (tester) async {
        final l10n = await l10nFor(locale);
        for (final line in <String>[
          l10n.settingsYosysSlangChecking,
          l10n.settingsYosysSlangPresent,
          l10n.settingsYosysSlangAbsent,
          l10n.settingsYosysSlangProbeFailed,
        ]) {
          expect(line, contains('yosys-slang'));
          expect(line, isNot(contains('—')));
        }
        await _pump(tester, {
          'homebrew': FakeSlangAvailabilityService(),
        }, locale: locale);
        expect(_text(tester), l10n.settingsYosysSlangAbsent);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
