// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// NetCrux keeps no copy of chrome the suite shares, so the four products
/// cannot drift apart again:
///
///  - the educational-license chip's words are crux_license's localized set
///    (`cruxEduNoticeStringsOf`), never a NetCrux adapter or ARB keys;
///  - the keyboard context-menu key is crux_ide_layout's
///    `isCruxContextMenuKey` (Menu with or without Shift, and Shift+F10),
///    never a hand-written test of the Menu key.
void main() {
  Iterable<File> dartUnder(String dir) => Directory(dir)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => !p.split(f.path).contains('generated'));

  test('no EDU notice strings of its own', () {
    for (final arb in Directory('lib/l10n').listSync().whereType<File>()) {
      if (!arb.path.endsWith('.arb')) continue;
      expect(
        arb.readAsStringSync(),
        isNot(contains('"eduNotice')),
        reason: '${arb.path}: the chip reads the shared localized strings',
      );
    }
    for (final file in dartUnder('lib')) {
      expect(
        file.readAsStringSync(),
        isNot(contains('extends CruxEduNoticeStrings')),
        reason: '${file.path}: the chip reads the shared localized strings',
      );
    }
  });

  test('no hand-written context-menu key predicate', () {
    for (final file in dartUnder('lib')) {
      expect(
        file.readAsStringSync(),
        isNot(contains('LogicalKeyboardKey.contextMenu')),
        reason: '${file.path}: use isCruxContextMenuKey(event)',
      );
    }
  });
}
