// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/accent_strip_colors.dart';
import 'package:netcrux/core/theme/netcrux_theme.dart';

import '../../helpers/wcag_contrast.dart';

// AccentStripColors for each accent container, in the standard and the
// high-contrast NetCrux themes. The ratios are the WCAG 2.1 formula computed
// here (helpers/wcag_contrast.dart). Under high contrast the strip's text
// must reach 7:1 and at least the standard theme's matched pair, its outline
// 3:1 on its fill and on the surface round it, and the primary colour (a
// tertiary button's label on the strip) 7:1 on the fill.

typedef _Role = AccentStripColors Function(BuildContext);

final _roles = <String, _Role>{
  'secondary': AccentStripColors.secondary,
  'tertiary': AccentStripColors.tertiary,
  'error': AccentStripColors.error,
};

Future<(AccentStripColors, ColorScheme)> _resolve(
  WidgetTester tester, {
  required _Role role,
  required Brightness brightness,
  required bool highContrast,
}) async {
  final dark = brightness == Brightness.dark;
  final theme = highContrast
      ? (dark
            ? NetcruxTheme.highContrastDark()
            : NetcruxTheme.highContrastLight())
      : (dark ? NetcruxTheme.dark() : NetcruxTheme.light());
  late AccentStripColors strip;
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(highContrast: highContrast),
      child: Theme(
        data: theme,
        child: Builder(
          builder: (context) {
            strip = role(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return (strip, theme.colorScheme);
}

void main() {
  for (final MapEntry(key: name, value: role) in _roles.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('$name strip, ${brightness.name}: standard is the matched '
          'container pair, unoutlined', (tester) async {
        final (strip, scheme) = await _resolve(
          tester,
          role: role,
          brightness: brightness,
          highContrast: false,
        );
        expect(strip.outlined, isFalse);
        expect(strip.border, isNull);
        expect(strip.shape(), isNull);
        final (container, onContainer) = switch (name) {
          'secondary' => (
            scheme.secondaryContainer,
            scheme.onSecondaryContainer,
          ),
          'tertiary' => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
          _ => (scheme.errorContainer, scheme.onErrorContainer),
        };
        expect(strip.fill, container);
        expect(strip.foreground, onContainer);
      });

      testWidgets('$name strip, ${brightness.name}: high contrast reads at '
          'least 7:1 and the standard pair, outline at least 3:1', (
        tester,
      ) async {
        final (standard, _) = await _resolve(
          tester,
          role: role,
          brightness: brightness,
          highContrast: false,
        );
        final (strip, scheme) = await _resolve(
          tester,
          role: role,
          brightness: brightness,
          highContrast: true,
        );
        final text = wcagContrast(strip.foreground, strip.fill);
        expect(text, greaterThanOrEqualTo(7));
        expect(
          text,
          greaterThanOrEqualTo(
            wcagContrast(standard.foreground, standard.fill),
          ),
        );
        expect(
          wcagContrast(scheme.primary, strip.fill),
          greaterThanOrEqualTo(7),
          reason: 'a tertiary button label on the strip',
        );
        expect(strip.outlined, isTrue);
        expect(
          wcagContrast(strip.edge!, strip.fill),
          greaterThanOrEqualTo(3),
        );
        expect(
          wcagContrast(strip.edge!, scheme.surface),
          greaterThanOrEqualTo(3),
        );
        expect(
          (strip.border! as Border).top.width,
          kAccentStripOutlineWidth,
        );
      });
    }
  }
}
