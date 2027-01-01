// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The hint under a note's reply field, shown while no name is set, sends the
// user to the exact control: the Settings category and the field's own label,
// both taken from the l10n, written as a "Settings > General" path. A hint
// that only said "Settings" left the user to hunt for the field.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _arb(String locale) =>
    jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  for (final locale in const ['en', 'ja', 'ko', 'zh', 'zh_CN']) {
    test('$locale: the reply hint names Settings > General and the field', () {
      final arb = _arb(locale);
      final hint = arb['annotationThreadSetName'] as String;
      final path = '${arb['settingsTitle']} > ${arb['settingsGeneralSection']}';
      expect(hint, contains(path));
      expect(hint, contains(arb['settingsNoteAuthorNameLabel'] as String));
      expect(hint, isNot(contains('→')));
    });
  }
}
