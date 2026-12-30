// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/services/liberty/liberty_library.dart';
import 'package:netcrux/services/liberty/liberty_parser.dart';

/// A hand-written library with the `pg_pin` shapes a power-aware library
/// has: a header switch whose switched rail is an `output` `pg_pin`, a cell
/// whose supply pins say `direction : input` or `inout`, one with no
/// direction, and one with a direction the reader does not know. Expected
/// values are read off this text, not from the reader.
const String _library = '''
library (pgdir) {
  cell (HDR) {
    pg_pin (VPWR) { pg_type : primary_power ; direction : input ; }
    pg_pin (VGND) { pg_type : primary_ground ; }
    pg_pin (VVDD) {
      voltage_name : VVDD ;
      pg_type : internal_power ;
      direction : OUTPUT ;
    }
    pin (SLEEP) { direction : input ; }
  }
  cell (TIE) {
    pg_pin (VDD) { direction : inout ; pg_type : primary_power ; }
    pg_pin (VSS) { direction : internal ; pg_type : primary_ground ; }
    pin (HI) { direction : output ; function : "1" ; }
  }
}
''';

void main() {
  group('pg_pin direction', () {
    final lib = LibertyParser.parseString(_library, path: 'pgdir.lib');
    final hdr = lib.cells.firstWhere((c) => c.name == 'HDR');
    final tie = lib.cells.firstWhere((c) => c.name == 'TIE');

    test('an output pg_pin is read as output, case-insensitively', () {
      expect(hdr.pgPinDirections['VVDD'], LibertyPortDirection.output);
      expect(hdr.pgPins['VVDD'], 'internal_power');
    });

    test('input and inout are kept as declared', () {
      expect(hdr.pgPinDirections['VPWR'], LibertyPortDirection.input);
      expect(tie.pgPinDirections['VDD'], LibertyPortDirection.inout);
    });

    test('a pg_pin without a direction, or an unknown one, is absent', () {
      expect(hdr.pgPinDirections.containsKey('VGND'), isFalse);
      expect(tie.pgPinDirections.containsKey('VSS'), isFalse);
      // The type is still read.
      expect(tie.pgPins['VSS'], 'primary_ground');
    });

    test('every pg_pin stays an inout port whatever its direction', () {
      final ports = {for (final p in hdr.ports) p.name: p.direction};
      expect(ports['VVDD'], LibertyPortDirection.inout);
      expect(ports['VPWR'], LibertyPortDirection.inout);
      expect(ports['SLEEP'], LibertyPortDirection.input);
    });

    test('the cache form round-trips the directions', () {
      final json = jsonDecode(jsonEncode(lib.toJson())) as Map<String, Object?>;
      final back = LibertyLibrary.fromJson(json);
      final hdrBack = back.cells.firstWhere((c) => c.name == 'HDR');
      expect(hdrBack.pgPinDirections, hdr.pgPinDirections);
      final tieBack = back.cells.firstWhere((c) => c.name == 'TIE');
      expect(tieBack.pgPinDirections, tie.pgPinDirections);
    });

    test('a cache entry written before directions were kept reads as none', () {
      final cell = LibertyCell.fromJson(const <String, Object?>{
        'name': 'OLD',
        'ports': <Object?>[],
        'pg': <String, Object?>{'VDD': 'primary_power'},
      });
      expect(cell.pgPinDirections, isEmpty);
      expect(cell.pgPins, <String, String?>{'VDD': 'primary_power'});
    });
  });
}
