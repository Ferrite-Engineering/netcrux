// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/features/diagnostics/widgets/tab_diagnostics_drawer.dart';
import 'package:netcrux/features/project/providers/elaboration_diagnostics_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import '../../helpers/crux_finders.dart';

void main() {
  group('TabDiagnosticsDrawer', () {
    Widget app(Locale locale) {
      return ProviderScope(
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: const [
            L10N.delegate,
            cruxMaterialLocalizationsDelegate,
            GlobalWidgetsLocalizations.delegate,
            cruxCupertinoLocalizationsDelegate,
          ],
          supportedLocales: L10N.supportedLocales,
          home: const Scaffold(body: TabDiagnosticsDrawer()),
        ),
      );
    }

    for (final locale in const <Locale>[
      Locale('en'),
      Locale('zh', 'CN'),
      Locale('ja'),
      Locale('ko'),
    ]) {
      testWidgets('renders empty state without exceptions ($locale)', (
        tester,
      ) async {
        await tester.pumpWidget(app(locale));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('renders parsed diagnostics from the stderr provider', (
      tester,
    ) async {
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(
                localizationsDelegates: [
                  L10N.delegate,
                  cruxMaterialLocalizationsDelegate,
                  GlobalWidgetsLocalizations.delegate,
                  cruxCupertinoLocalizationsDelegate,
                ],
                supportedLocales: L10N.supportedLocales,
                home: Scaffold(body: TabDiagnosticsDrawer()),
              );
            },
          ),
        ),
      );
      container
          .read(elaborationStderrProvider.notifier)
          .set('Warning: top.v:42: signal foo unused');
      await tester.pumpAndSettle();
      expect(find.textContaining('foo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('draws owned controls: three severity chips that filter, rows '
        'with a copy button', (tester) async {
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          child: Builder(
            builder: (context) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(
                localizationsDelegates: [
                  L10N.delegate,
                  cruxMaterialLocalizationsDelegate,
                  GlobalWidgetsLocalizations.delegate,
                  cruxCupertinoLocalizationsDelegate,
                ],
                supportedLocales: L10N.supportedLocales,
                home: Scaffold(body: TabDiagnosticsDrawer()),
              );
            },
          ),
        ),
      );
      container
          .read(elaborationStderrProvider.notifier)
          .set(
            'Warning: top.v:42: signal foo unused\n'
            'Info: top.v:7: net bar has no loads\n',
          );
      await tester.pumpAndSettle();
      final l10n = L10N.of(tester.element(find.byType(TabDiagnosticsDrawer)));

      expect(find.byType(CruxChip), findsNWidgets(3));
      expect(find.byType(CruxListRow), findsNWidgets(2));
      expect(find.byType(CruxIconButton), findsNWidgets(2));
      expect(
        find.bySemanticsLabel(l10n.elaborationDiagnosticsCopyEntry),
        findsNWidgets(2),
      );

      // A chip is a toggle: switching Warnings off drops its row.
      await tester.tap(cruxText(l10n.diagnosticSeverityWarning));
      await tester.pumpAndSettle();
      expect(find.byType(CruxListRow), findsOneWidget);
      expect(find.textContaining('foo'), findsNothing);
      expect(find.textContaining('bar'), findsOneWidget);
    });
  });
}
