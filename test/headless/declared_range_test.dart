// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Bits are named by the index the source declares.
//
// `spec/fixtures/ranges.json` is Yosys 0.70's write_json of
// `spec/fixtures/ranges.v`:
//
//   module ranges(input [31:2] a, input [0:7] b, output [3:0] y,
//                 output [0:3] z);
//     assign y = ~a[5:2];
//     assign z = ~b[2:5];
//   endmodule
//
// Expected names, derived by hand from the format (bits least significant
// first; the bit at position p has index offset + p, or, for an up-to range,
// offset + width - 1 - p):
//
// - `a` is [31:2], offset 2, bits 2..31. The first $not's A is bits 2..5,
//   positions 0..3, indices 2..5: `ranges.a[5:2]`; its single bits are
//   a[2] (bit 2) up to a[31] (bit 31).
// - `b` is [0:7], up-to, bits 32..39 (b[7] down to b[0]). The second
//   $not's A is bits 34..37, positions 2..5, indices 5..2: `ranges.b[2:5]`.
// - `y` and `z` are whole: `ranges.y`, `ranges.z`.

@TestOn('vm')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:path/path.dart' as p;

import 'support/fake_elaborator.dart';

void main() {
  final design = p.absolute('spec', 'fixtures', 'ranges.json');

  Future<Map<String, Object?>> connections(String name) async {
    final cli = NetCruxCli(
      reader: NetDesignReader(elaborator: FakeElaborator.failing()),
      telemetry: () => null,
    );
    final doc = await cli.document('connections', <String>[
      design,
      name,
      '--json',
    ]);
    return jsonDecode(doc.render()) as Map<String, Object?>;
  }

  Map<String, String> pinNets(Map<String, Object?> doc) => <String, String>{
    for (final pin
        in ((doc['body']! as Map<String, Object?>)['pins']! as List<Object?>)
            .cast<Map<String, Object?>>())
      pin['pin']! as String: pin['net']! as String,
  };

  test('a slice of [31:2] is named by its declared indices', () async {
    final doc = await connections(r'ranges.$not$ranges.v:2$1');
    expect(doc['outcome'], 'completed');
    expect(pinNets(doc), <String, String>{
      'A': 'ranges.a[5:2]',
      'Y': 'ranges.y',
    });
  });

  test('a slice of [0:7] is named up-to, as the source writes it', () async {
    final doc = await connections(r'ranges.$not$ranges.v:3$2');
    expect(doc['outcome'], 'completed');
    expect(pinNets(doc), <String, String>{
      'A': 'ranges.b[2:5]',
      'Y': 'ranges.z',
    });
  });

  test('a net named with a declared bit select is found', () async {
    for (final name in <String>['ranges.a[31]', 'ranges.a[5:2]', 'a[2]']) {
      final doc = await connections(name);
      expect(doc['outcome'], 'completed', reason: name);
      expect(
        (doc['body']! as Map<String, Object?>)['path'],
        'ranges.a',
        reason: name,
      );
    }
  });
}
