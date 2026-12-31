// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/netcrux_theme.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/features/diagnostics/widgets/tab_diagnostics_drawer.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

import '../../helpers/wcag_contrast.dart';

// The fatal-error banner of the Diagnostics drawer under the operating
// system's "increase contrast" setting. The banner is the error container
// under its own text colour, which reads in every scheme; its glyph was the
// error colour, which the high-contrast theme's maximum-contrast scheme puts
// about 1.6:1 from the error container. Ratios are the WCAG 2.1 formula
// computed here (helpers/wcag_contrast.dart): text at least 7:1, the glyph
// at least 3:1, each at least what the standard theme gives.

class _FailedNetlist extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async {
    throw const LoadedNetlistException(
      'Yosys is not available: not found on PATH',
    );
  }
}

/// The banner's fill and the colours of its glyph and its title.
typedef _Banner = ({Color fill, Color glyph, Color title});

Future<_Banner> _pumpBanner(
  WidgetTester tester, {
  required Brightness brightness,
  required bool highContrast,
}) async {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(highContrast: highContrast);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final dark = brightness == Brightness.dark;
  final theme = highContrast
      ? (dark
            ? NetcruxTheme.highContrastDark()
            : NetcruxTheme.highContrastLight())
      : (dark ? NetcruxTheme.dark() : NetcruxTheme.light());
  // A fresh tree, so the theme is not animated from the last pump's.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [loadedNetlistProvider.overrideWith(_FailedNetlist.new)],
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: const [
          L10N.delegate,
          cruxMaterialLocalizationsDelegate,
          GlobalWidgetsLocalizations.delegate,
          cruxCupertinoLocalizationsDelegate,
        ],
        supportedLocales: L10N.supportedLocales,
        home: const Scaffold(body: TabDiagnosticsDrawer()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  final l10n = L10N.of(tester.element(find.byType(TabDiagnosticsDrawer)));
  final title = find.text(l10n.elaborationDiagnosticsFatal);
  expect(title, findsOneWidget);
  final box = tester.widget<Container>(
    find.ancestor(of: title, matching: find.byType(Container)).first,
  );
  return (
    fill: (box.decoration! as BoxDecoration).color!,
    glyph: tester.widget<Icon>(find.byIcon(Icons.error_outline)).color!,
    title: tester.widget<Text>(title).style!.color!,
  );
}

void main() {
  for (final brightness in Brightness.values) {
    group('fatal-error banner under high contrast, ${brightness.name}', () {
      testWidgets('title at least 7:1 and glyph at least 3:1, each at least '
          'the standard theme', (tester) async {
        final standard = await _pumpBanner(
          tester,
          brightness: brightness,
          highContrast: false,
        );
        final high = await _pumpBanner(
          tester,
          brightness: brightness,
          highContrast: true,
        );

        final title = wcagContrast(high.title, high.fill);
        expect(title, greaterThanOrEqualTo(7), reason: 'title');
        expect(
          title,
          greaterThanOrEqualTo(wcagContrast(standard.title, standard.fill)),
          reason: 'title against the standard theme',
        );

        final glyph = wcagContrast(high.glyph, high.fill);
        expect(glyph, greaterThanOrEqualTo(3), reason: 'glyph');
        expect(
          glyph,
          greaterThanOrEqualTo(wcagContrast(standard.glyph, standard.fill)),
          reason: 'glyph against the standard theme',
        );
      });

      testWidgets('the standard theme keeps the error-coloured glyph', (
        tester,
      ) async {
        final standard = await _pumpBanner(
          tester,
          brightness: brightness,
          highContrast: false,
        );
        final scheme = brightness == Brightness.dark
            ? NetcruxTheme.dark().colorScheme
            : NetcruxTheme.light().colorScheme;
        expect(standard.glyph, scheme.error);
        expect(standard.fill, scheme.errorContainer);
      });
    });
  }
}
