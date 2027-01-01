// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:io';

import 'package:crux_guards/crux_guards.dart';
import 'package:flutter_test/flutter_test.dart';

// No accent container (primary, secondary, tertiary or error) is made
// translucent in lib/ outside a high-contrast branch. The high-contrast
// theme's maximum-contrast scheme turns those containers light on dark and
// dark on light, so at part alpha one lands mid-tone and no text reads on
// it. The scanner is crux_guards' `cruxAuditTranslucentContainerFills`; a
// site whose `MediaQuery.highContrastOf` branch draws the cue another way
// carries `// crux-hc: guarded, <where>` above it. An opaque container
// under text that is not its matched on-container colour is invisible to
// the scan; the widgets' own high-contrast tests measure those
// (`lib/core/theme/accent_strip_colors.dart` draws the strips).

void main() {
  test('no translucent accent-container fill outside a high-contrast '
      'branch', () {
    final sources = [
      for (final f in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'))
          CruxGuardSource(
            path: f.path.replaceAll(r'\', '/'),
            source: f.readAsStringSync(),
          ),
    ];

    final result = cruxAuditTranslucentContainerFills(sources: sources);

    expect(result.filesScanned, greaterThan(100));
    expect(result.isClean, isTrue, reason: result.describe());
    // The open core tints with no accent container at part alpha today.
    // Exact, so a new marked site is a reviewed change here.
    expect(result.matchesSeen, 0);
  });
}
