// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Static guard: every technical value (a net or cell name, a path, a time, a
// count in a table) is drawn in the suite's one bundled face, JetBrains Mono,
// through crux_theme's `kCruxTechnicalValueStyle` or `kCruxMonoFontFamily`.
//
// A bare `'monospace'` family is whatever the platform maps it to (Menlo,
// Consolas, DejaVu Sans Mono or nothing at all in a browser), so the same
// value reads differently in each product and on each machine. A
// `'JetBrainsMono'` family without the package prefix asks for a font no
// build bundles. The shared style carries the platform faces as fallbacks for
// characters the bundled font does not draw.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String _code(String source) => source
    .split('\n')
    .map((line) {
      final comment = line.indexOf('//');
      return comment < 0 ? line : line.substring(0, comment);
    })
    .join('\n');

void main() {
  test('no source names a font family the suite does not bundle', () {
    final pattern = RegExp('''['"](monospace|JetBrains ?Mono)['"]''');
    final findings = <String>[];
    var scanned = 0;
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = p.posix.joinAll(p.split(entity.path));
      if (rel.contains('/generated/') || rel.endsWith('.g.dart')) continue;
      scanned++;
      final lines = _code(entity.readAsStringSync()).split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (pattern.hasMatch(lines[i])) {
          findings.add(
            '$rel:${i + 1}: ${lines[i].trim()} '
            '(use kCruxTechnicalValueStyle or kCruxMonoFontFamily)',
          );
        }
      }
    }
    expect(scanned, greaterThan(100), reason: 'lib/ was not found');
    expect(findings, isEmpty, reason: findings.join('\n'));
  });
}
