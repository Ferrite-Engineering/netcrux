// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/app_info/app_version.dart';

void main() {
  test('the app version is the pubspec version without its build number', () {
    final line = File(
      'pubspec.yaml',
    ).readAsLinesSync().firstWhere((l) => l.startsWith('version: '));
    final version = line.substring('version: '.length).split('+').first;
    expect(kNetCruxAppVersion, version);
  });
}
