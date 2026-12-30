// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A summary box's label with no translation at hand (`netcrux render`, the
// SVG exporter's default) is the app's English label, so a one-frame render
// writes the file Export as SVG writes under English. The oracle is the
// app's English strings (`app_en.arb`, through the generated lookup), not
// the fallback's own code.

import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/features/viewer/rendering/fanout_summary_labels.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

FanoutSummary _box(FanoutGroupBy groupBy, String key, int count) =>
    FanoutSummary(
      netId: 7,
      index: 0,
      driverPortId: 'port:clk',
      groupBy: groupBy,
      groupKey: key,
      sinkPortIds: <String>[for (var i = 0; i < count; i++) 'ff$i:C'],
      edgeIds: <String>[for (var i = 0; i < count; i++) 'e_7_$i'],
    );

void main() {
  final en = lookupL10N(const Locale('en'));

  for (final (name, box) in <(String, FanoutSummary)>[
    ('a Yosys cell type', _box(FanoutGroupBy.cellType, r'$dff', 812)),
    ('a library cell type', _box(FanoutGroupBy.cellType, 'DFFR_X1', 3)),
    ('a thousand and more', _box(FanoutGroupBy.cellType, r'$dff', 1534)),
    ('a million and more', _box(FanoutGroupBy.cellType, r'$dff', 1234567)),
    ('a submodule', _box(FanoutGroupBy.module, 'u_core.u_alu', 40)),
    ("the scope's own cells", _box(FanoutGroupBy.module, '', 40)),
    ('module ports', _box(FanoutGroupBy.cellType, 'port:', 5)),
    for (final role in FanoutPinRole.values)
      ('the ${role.name} role', _box(FanoutGroupBy.pinRole, role.name, 9)),
  ]) {
    test('the fallback label is the English label for $name', () {
      expect(fanoutSummaryFallbackLabel(box), fanoutSummaryLabel(box, en));
    });
  }

  test('the count is grouped in thousands', () {
    expect(
      fanoutSummaryFallbackLabel(_box(FanoutGroupBy.cellType, r'$dff', 1534)),
      'DFF ×1,534',
    );
  });
}
