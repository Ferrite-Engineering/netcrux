// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// No English string NetCrux shows carries an em dash (suite copy rule). A
// colon, a comma, parentheses or a full stop says the same thing. A value
// that is only the dash is an empty-cell glyph, not prose, and is allowed.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('en: no message value uses an em dash in prose', () {
    final arb =
        jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    final offenders = <String>[
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            (e.value as String).trim() != '—' &&
            (e.value as String).contains('—'))
          e.key,
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
