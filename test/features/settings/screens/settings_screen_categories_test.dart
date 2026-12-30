// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_settings/crux_settings.dart';
import 'package:crux_settings_ui/crux_settings_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/enums/elaboration_time_limit.dart';
import 'package:netcrux/domain/enums/yosys_path_mode.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/settings/screens/settings_screen.dart';
import 'package:netcrux/features/settings/widgets/color_theme_section.dart';
import 'package:netcrux/features/settings/widgets/fanout_summary_tile.dart';
import 'package:netcrux/features/settings/widgets/layout_cell_limit_tile.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/remote/cxp/netcrux_cxp_binding.dart';
import 'package:netcrux/services/settings/netcrux_settings_codec.dart';
import 'package:netcrux/services/yosys/yosys_availability_provider.dart';
import 'package:netcrux/services/yosys/yosys_executable_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/fake_slang_availability_service.dart';

/// The layout limit's control: the Engines page holds a second int
/// control, the high fan-out limit's.
Finder _layoutLimitControl() => find.descendant(
  of: find.byType(LayoutCellLimitTile),
  matching: find.byType(CruxSegmentedControl<int>),
);

/// Drives each Settings category's tiles through the real screen, so the
/// settings-write path (segmented buttons, switches, text fields →
/// `appSettingsProvider` → `SettingsService`) is exercised rather than
/// only the shell layout.
Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      settingsServiceProvider.overrideWithValue(
        SettingsService<AppSettings>(
          const NetcruxSettingsCodec(),
          prefsOverride: prefs,
        ),
      ),
      // The CXP section reads the shared lifecycle; no runtime binds a socket.
      cruxCxpProductBindingProvider.overrideWithValue(kNetcruxCxpBinding),
      cruxCxpLaunchSettingsProvider.overrideWithValue(
        const CruxCxpSettings(enabled: true, port: 54323),
      ),
      cruxCxpRuntimeProvider.overrideWith((_) async => null),
      // Engines shows whether Yosys has yosys-slang; no Yosys is spawned.
      yosysAvailabilityServiceProvider.overrideWithValue(
        FakeSlangAvailabilityService(),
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
        home: const SettingsScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return container;
}

/// Selects a rail category by its localized title. The wide layout renders
/// the rail and the detail pane side by side, so the title appears twice
/// once selected; tapping the first (rail) occurrence is what the user does.
Future<void> _openCategory(WidgetTester tester, String title) async {
  await tester.tap(find.text(title).first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

AppSettings _settings(ProviderContainer c) =>
    c.read(appSettingsProvider).value ?? const AppSettings.defaults();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<L10N> l10nFor(Locale locale) => L10N.delegate.load(locale);

  testWidgets('General → auto-reload mode writes the setting', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsGeneralSection);
    expect(find.text(l10n.settingsAutoReloadLabel), findsOneWidget);

    await tester.tap(find.text(l10n.settingsAutoReloadOff));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_settings(container).core.autoReloadMode, AutoReloadMode.off);

    await tester.tap(find.text(l10n.settingsAutoReloadPrompt));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_settings(container).core.autoReloadMode, AutoReloadMode.prompt);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Appearance shows only the color-preset picker (no theme-mode '
      'selector)', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsAppearanceSection);
    // There is no System/Light/Dark selector — brightness follows the
    // active color preset (WaveCrux model).
    //
    // Literal English rather than an l10n getter: the four
    // `settingsThemeMode*` keys were deleted on 2026-08-17 with the rest of
    // the dead-key sweep, and this assertion was the only thing keeping
    // `settingsThemeModeLabel` alive — a key referenced solely by a test
    // asserting it never renders. The strings are what the removed selector
    // said, which is exactly what this guard needs to keep out.
    for (final removed in const ['Theme', 'System', 'Light', 'Dark']) {
      expect(find.text(removed), findsNothing, reason: '$removed resurfaced');
    }
    expect(find.byType(ColorThemeSection), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → path mode reveals the custom-path field only in '
      'custom mode', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    expect(find.text(l10n.settingsYosysPathLabel), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text(l10n.yosysPathModeCustom));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_settings(container).yosysPathMode, YosysPathMode.custom);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text(l10n.yosysPathModeAuto));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(_settings(container).yosysPathMode, YosysPathMode.autoDetect);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → the Yosys time limit offers Automatic, Extended and '
      'No limit, and a choice is saved', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    final control = tester.widget<CruxSegmentedControl<ElaborationTimeLimit>>(
      find.byType(CruxSegmentedControl<ElaborationTimeLimit>),
    );
    expect(control.segments.map((s) => s.value), ElaborationTimeLimit.values);
    expect(control.segments.map((s) => s.label), [
      l10n.settingsElaborationTimeLimitAutomatic,
      l10n.settingsElaborationTimeLimitExtended,
      l10n.settingsElaborationTimeLimitNone,
    ]);
    expect(control.selected, ElaborationTimeLimit.automatic);

    await tester.tap(
      find.descendant(
        of: find.byType(CruxSegmentedControl<ElaborationTimeLimit>),
        matching: find.text(l10n.settingsElaborationTimeLimitNone),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      _settings(container).elaborationTimeLimit,
      ElaborationTimeLimit.none,
    );

    await tester.tap(find.text(l10n.settingsElaborationTimeLimitExtended));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      _settings(container).elaborationTimeLimit,
      ElaborationTimeLimit.extended,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → the layout limit offers round numbers and No limit, '
      'and a choice is saved', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    expect(find.text(l10n.settingsLayoutCellLimitLabel), findsWidgets);
    final control = tester.widget<CruxSegmentedControl<int>>(
      _layoutLimitControl(),
    );
    expect(control.segments.map((s) => s.value), [
      20000,
      40000,
      80000,
      160000,
      0,
    ]);
    expect(control.selected, 40000);
    expect(_settings(container).layoutCellLimit, 40000);

    await tester.tap(
      find.descendant(
        of: _layoutLimitControl(),
        matching: find.text(l10n.settingsLayoutCellLimitNone),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_settings(container).layoutCellLimit, 0);

    await tester.tap(find.text(l10n.settingsLayoutCellLimitChoice(20000)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_settings(container).layoutCellLimit, 20000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → the native gate-level reader switch is on, and '
      'flipping it is saved', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    expect(l10n.settingsNativeReaderLabel, isNot(contains('beta')));
    expect(find.text(l10n.settingsNativeReaderLabel), findsWidgets);
    const key = Key('settingsNativeGateLevelReaderSwitch');
    expect(tester.widget<CruxFormRow>(find.byKey(key)).value, isTrue);

    await tester.tap(find.byKey(key));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<CruxFormRow>(find.byKey(key)).value, isFalse);
    expect(_settings(container).nativeGateLevelReader, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → a layout limit saved by hand is offered as a choice', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{
      'netcrux.layoutCellLimit': 55000,
    });
    await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    final control = tester.widget<CruxSegmentedControl<int>>(
      _layoutLimitControl(),
    );
    expect(control.segments.map((s) => s.value), [
      20000,
      40000,
      55000,
      80000,
      160000,
      0,
    ]);
    expect(control.selected, 55000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → the high fan-out limit offers powers of two and Off, '
      'the grouping three choices, and both are saved', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    expect(find.text(l10n.settingsFanoutSummaryLimitLabel), findsWidgets);
    final limit = find.descendant(
      of: find.byType(FanoutSummaryTile),
      matching: find.byType(CruxSegmentedControl<int>),
    );
    final control = tester.widget<CruxSegmentedControl<int>>(limit);
    expect(control.segments.map((s) => s.value), [16, 32, 64, 128, 0]);
    expect(control.selected, 32);

    await tester.ensureVisible(limit);
    await tester.tap(
      find.descendant(
        of: limit,
        matching: find.text(l10n.settingsFanoutSummaryLimitOff),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_settings(container).fanoutSummaryLimit, 0);

    final grouping = find.byType(CruxSegmentedControl<FanoutGroupBy>);
    expect(
      tester.widget<CruxSegmentedControl<FanoutGroupBy>>(grouping).selected,
      FanoutGroupBy.cellType,
    );
    await tester.ensureVisible(grouping);
    await tester.tap(
      find.descendant(
        of: grouping,
        matching: find.text(l10n.settingsFanoutGroupByPinRole),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(_settings(container).fanoutGroupBy, FanoutGroupBy.pinRole);
    expect(tester.takeException(), isNull);
  });

  // No Yosys binary ships with NetCrux, so a Bundled choice would resolve
  // exactly as Auto-detect does and read as a shipped feature.
  testWidgets('Engines → the Yosys path control offers only Auto-detect and '
      'Custom', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);

    final control = tester.widget<CruxSegmentedControl<YosysPathMode>>(
      find.byType(CruxSegmentedControl<YosysPathMode>),
    );
    expect(control.segments.map((s) => s.value), [
      YosysPathMode.autoDetect,
      YosysPathMode.custom,
    ]);
    expect(control.segments.map((s) => s.label), [
      l10n.yosysPathModeAuto,
      l10n.yosysPathModeCustom,
    ]);
    expect(find.text('Bundled'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Engines → a path mode saved as Bundled shows as Auto-detect and '
      'resolves through PATH', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{
      'netcrux.yosysPathMode': 'bundled',
    });
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    // The saved value loads untouched.
    expect(_settings(container).yosysPathMode, YosysPathMode.bundled);

    await _openCategory(tester, l10n.settingsEnginesSection);

    final control = tester.widget<CruxSegmentedControl<YosysPathMode>>(
      find.byType(CruxSegmentedControl<YosysPathMode>),
    );
    expect(control.selected, YosysPathMode.autoDetect);
    expect(find.byType(TextField), findsNothing);
    // With no bundled binary directory configured, the executable is the
    // plain PATH lookup, as Auto-detect gives.
    expect(container.read(effectiveYosysExecutableProvider), isNull);
    expect(tester.takeException(), isNull);
  });

  // The custom path is probed by running it, so the probe waits for typing
  // to pause. None of these steps lets it fire: a probe that did would run a
  // subprocess, and one left pending would fail the harness, which rejects a
  // test that ends with a timer still scheduled.
  testWidgets('Engines → a custom path probe waits for typing to pause, and '
      'is cancelled when the path is cleared or the field goes away', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEnginesSection);
    await tester.tap(find.text(l10n.yosysPathModeCustom));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.enterText(find.byType(TextField), '/no/such/yosys');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l10n.yosysCustomPathProbing), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(l10n.yosysCustomPathProbing), findsNothing);

    // Leaving custom mode inside the 400 ms window and ending the test there:
    // a probe the tile did not cancel as it went is still scheduled, and the
    // harness fails on it.
    await tester.enterText(find.byType(TextField), '/no/such/yosys');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(l10n.yosysPathModeAuto));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CXP Cross-Probe → server toggle writes the setting', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsCxpSectionTitle);
    final before = container.read(cruxCxpSettingsProvider).enabled;

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(container.read(cruxCxpSettingsProvider).enabled, !before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CXP Cross-Probe → port field commits (editor field moved to '
      'Editors)', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsCxpSectionTitle);
    final fields = find.byType(TextField);
    // The editor-command field lives in the dedicated Editors section, so
    // CXP holds only the port field.
    expect(fields, findsOneWidget);

    await tester.enterText(fields.first, '54999');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(container.read(cruxCxpSettingsProvider).port, 54999);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Editors → editor-command field commits', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsEditorsSection);
    final fields = find.byType(TextField);
    expect(fields, findsOneWidget);

    await tester.enterText(fields.first, 'code -g {file}:{line}');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(_settings(container).cxpEditorCommand, 'code -g {file}:{line}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shortcuts category renders its section', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pump(tester);
    final l10n = await l10nFor(const Locale('en'));

    await _openCategory(tester, l10n.settingsShortcutsSection);
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.takeException(), isNull);
  });

  group('locale sweep over every category', () {
    for (final locale in L10N.supportedLocales) {
      testWidgets('every category opens in ${locale.toLanguageTag()}', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1000, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await _pump(tester, locale: locale);
        final l10n = await l10nFor(locale);

        for (final title in <String>[
          l10n.settingsGeneralSection,
          l10n.settingsAppearanceSection,
          l10n.settingsEnginesSection,
          l10n.settingsEditorsSection,
          l10n.settingsCxpSectionTitle,
          l10n.settingsShortcutsSection,
        ]) {
          await _openCategory(tester, title);
          expect(
            tester.takeException(),
            isNull,
            reason: '$title must render in $locale',
          );
        }
      });
    }
  });
}
