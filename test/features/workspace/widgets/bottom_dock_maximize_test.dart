// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// LOCALE_SWEEP_EXEMPT: layout regression test (the bottom region's height
// with the dock maximized and restored); finds the button by key, asserts no
// localized copy.
import 'package:crux_material/crux_material.dart';
import 'package:crux_settings/crux_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/viewer/providers/bottom_dock_maximized_provider.dart';
import 'package:netcrux/features/viewer/providers/panel_layout_provider.dart';
import 'package:netcrux/features/viewer/widgets/netcrux_ide_layout.dart';
import 'package:netcrux/features/workspace/widgets/netcrux_docks.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/settings/netcrux_settings_codec.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The bottom dock's maximize button, which only WaveCrux's bottom dock had:
/// it raises the dock to the window's height (less the canvas floor), and a
/// second press, a divider drag or a collapse restores the stored height.
void main() {
  testWidgets('maximize raises the bottom dock and restore brings it back', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsServiceProvider.overrideWithValue(
            SettingsService<AppSettings>(
              const NetcruxSettingsCodec(),
              prefsOverride: prefs,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: L10N.localizationsDelegates,
          supportedLocales: L10N.supportedLocales,
          home: Scaffold(
            body: SizedBox.expand(
              child: Consumer(
                builder: (context, ref, _) {
                  container = ProviderScope.containerOf(context);
                  return NetcruxIdeLayout(
                    hierarchyBuilder: (_, _) => const SizedBox(),
                    centerBuilder: (_, _) => const SizedBox(),
                    inspectorBuilder: (_, _) => const SizedBox(),
                    diagnosticsBuilder: (_, _) => const NetcruxBottomDock(),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await container.read(appSettingsProvider.future);
    await container
        .read(panelLayoutProvider.notifier)
        .setDiagnosticsVisible(visible: true);
    await tester.pumpAndSettle();

    double dockHeight() =>
        tester.getSize(find.byType(NetcruxBottomDock)).height;
    final normal = dockHeight();
    final button = find.byKey(const ValueKey('cruxDockMaximize'));
    expect(button, findsOneWidget);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(container.read(bottomDockMaximizedProvider), isTrue);
    // The window less the canvas floor: far more than the stored height.
    expect(dockHeight(), greaterThan(normal * 2));

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(container.read(bottomDockMaximizedProvider), isFalse);
    expect(dockHeight(), closeTo(normal, 1));
    expect(tester.takeException(), isNull);
  });

  test('collapsing or resizing the dock restores it', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final maximized = container.read(bottomDockMaximizedProvider.notifier)
      ..toggle();
    expect(container.read(bottomDockMaximizedProvider), isTrue);
    maximized.clear();
    expect(container.read(bottomDockMaximizedProvider), isFalse);
  });
}
