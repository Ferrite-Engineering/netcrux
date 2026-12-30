// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

void main() {
  test('Settings diagnostics toggle reads "Enable diagnostics"', () {
    expect(
      lookupL10N(const Locale('en')).diagnosticsSettingsLabel,
      'Enable diagnostics',
    );
  });

  test('every shipped locale matches the LintCrux translation', () {
    expect(lookupL10N(const Locale('ja')).diagnosticsSettingsLabel, '診断を有効にする');
    expect(lookupL10N(const Locale('ko')).diagnosticsSettingsLabel, '진단 사용');
    expect(lookupL10N(const Locale('zh')).diagnosticsSettingsLabel, '启用诊断');
    expect(
      lookupL10N(const Locale('zh', 'CN')).diagnosticsSettingsLabel,
      '启用诊断',
    );
  });
}
