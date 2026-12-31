// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Tab order through the confirmation a link raises for a file the user has
// not opened, pinned as a transcript of what a screen reader reads: the dialog
// is announced by its title, focus starts on Cancel, Tab reaches Open and
// stays inside the dialog.
//
// LOCALE_SWEEP_EXEMPT: the transcript is an English golden of the Tab order;
// the dialog's layout in every locale is swept by
// open_link_confirm_dialog_test.dart.

import 'package:crux_a11y/crux_a11y_testing.dart';
import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/features/links/widgets/open_link_confirm_dialog.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

const String _golden = 'test/accessibility/goldens/link_confirm.txt';
const String _path = '/home/me/rtl/uart_tx.json';

void main() {
  testWidgets(
    'the link confirmation is announced by its title and walked Cancel, Open',
    (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: const <ThemeExtension<dynamic>>[CruxDesktopTokens()],
          ),
          localizationsDelegates: L10N.localizationsDelegates,
          supportedLocales: L10N.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const Key('open'),
                  onPressed: () => OpenLinkConfirmDialog.show(context, _path),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      final l10n = await L10N.delegate.load(const Locale('en'));

      // Focus arrives on Cancel, named, before any Tab is pressed.
      expectFocusAnnounced(
        tester,
        named: l10n.linkConfirmCancel,
        context: 'link confirmation',
      );

      final dialog = tester.getSemantics(
        find.bySemanticsLabel(l10n.linkConfirmTitle),
      );
      expect(
        dialog.label,
        l10n.linkConfirmTitle,
        reason: 'the dialog is announced by its title',
      );

      // Taken from no focus, so the transcript starts at the first stop
      // rather than one Tab past Cancel.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      final walk = await walkFocus(tester);

      expectCleanFocusWalk(walk, context: 'link confirmation');
      final lines = walk.stops.map((s) => s.line).toList();
      for (final named in <String>[
        l10n.linkConfirmCancel,
        l10n.linkConfirmOpen,
      ]) {
        expect(
          lines.any((line) => line.contains(named)),
          isTrue,
          reason: '"$named" is not a named Tab stop:\n${walk.transcript}',
        );
      }
      expect(
        lines,
        isNot(contains('open button')),
        reason: 'nothing behind the dialog is reachable:\n${walk.transcript}',
      );
      expectFocusWalkGolden(walk, _golden);
      handle.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
