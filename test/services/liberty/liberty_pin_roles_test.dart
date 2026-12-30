// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Liberty half of the high-fanout pin-role rule: a cell's reset pins
// are the inputs its storage group's `clear` and `preset` read, its enable
// pins a latch's `enable` or a flip-flop's enable-named input that
// `next_state` reads, its clock pins those marked `clock : true` whatever
// the cell is drawn as. The cells below follow the sky130_fd_sc_hd data
// sheets (dfrtp, dfstp, edfxtp, dlxtp), cut down to the attributes the rule
// reads; the clock gates are read from the PDK fixture itself.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/services/layout/fanout_pin_role.dart';
import 'package:netcrux/services/liberty/liberty_cell_index.dart';
import 'package:netcrux/services/liberty/liberty_library.dart';
import 'package:netcrux/services/liberty/liberty_parser.dart';

LibertyPort _in(String name) =>
    LibertyPort(name: name, direction: LibertyPortDirection.input);

LibertyPort _out(String name) =>
    LibertyPort(name: name, direction: LibertyPortDirection.output);

void main() {
  test('dfrtp: the clear expression names the reset', () {
    final symbol = libertyCellSymbolFor(
      LibertyCell(
        name: 'dfrtp',
        ports: <LibertyPort>[_in('CLK'), _in('D'), _in('RESET_B'), _out('Q')],
        functions: const <String, String>{'Q': 'IQ'},
        clockPins: const <String>['CLK'],
        storage: LibertyStorage(
          kind: LibertyStorageKind.flipFlop,
          stateNames: const <String>['IQ', 'IQ_N'],
          clockedOn: 'CLK',
          nextState: 'D',
          clear: '!RESET_B',
        ),
      ),
    )!;
    expect(symbol.kind, CellKind.flipFlop);
    expect(symbol.clockPins, <String>{'CLK'});
    expect(symbol.roleClockPins, <String>{'CLK'});
    expect(symbol.resetPins, <String>{'RESET_B'});
    expect(symbol.enablePins, isEmpty);
    expect(symbol.hasStorageGroup, isTrue);
  });

  test('dfstp: the preset expression names a reset too', () {
    final symbol = libertyCellSymbolFor(
      LibertyCell(
        name: 'dfstp',
        ports: <LibertyPort>[_in('CLK'), _in('D'), _in('SET_B'), _out('Q')],
        functions: const <String, String>{'Q': 'IQ'},
        storage: LibertyStorage(
          kind: LibertyStorageKind.flipFlop,
          stateNames: const <String>['IQ', 'IQ_N'],
          clockedOn: 'CLK',
          nextState: 'D',
          preset: '!SET_B',
        ),
      ),
    )!;
    expect(symbol.resetPins, <String>{'SET_B'});
  });

  test('edfxtp: an enable folded into next_state is found by its name', () {
    final symbol = libertyCellSymbolFor(
      LibertyCell(
        name: 'edfxtp',
        ports: <LibertyPort>[_in('CLK'), _in('D'), _in('DE'), _out('Q')],
        functions: const <String, String>{'Q': 'IQ'},
        storage: LibertyStorage(
          kind: LibertyStorageKind.flipFlop,
          stateNames: const <String>['IQ', 'IQ_N'],
          clockedOn: 'CLK',
          nextState: '(D&DE) | (IQ&!DE)',
        ),
      ),
    )!;
    expect(symbol.enablePins, <String>{'DE'});
    expect(symbol.resetPins, isEmpty);
  });

  test('dlxtp: a latch enable is an enable', () {
    final symbol = libertyCellSymbolFor(
      LibertyCell(
        name: 'dlxtp',
        ports: <LibertyPort>[_in('D'), _in('GATE'), _out('Q')],
        functions: const <String, String>{'Q': 'IQ'},
        storage: LibertyStorage(
          kind: LibertyStorageKind.latch,
          stateNames: const <String>['IQ', 'IQ_N'],
          enable: 'GATE',
          dataIn: 'D',
        ),
      ),
    )!;
    expect(symbol.kind, CellKind.latch);
    expect(symbol.enablePins, <String>{'GATE'});
  });

  test('dlxtp with its enable marked clock : true: an enable, not a clock', () {
    // sky130_fd_sc_hd__dlxtp_1's GATE is `clock : "true"` (pdk/REVIEW.md).
    final symbol = libertyCellSymbolFor(
      LibertyCell(
        name: 'dlxtp',
        ports: <LibertyPort>[_in('D'), _in('GATE'), _out('Q')],
        functions: const <String, String>{'Q': 'IQ'},
        clockPins: const <String>['GATE'],
        storage: LibertyStorage(
          kind: LibertyStorageKind.latch,
          stateNames: const <String>['IQ', 'IQ_N'],
          enable: 'GATE',
          dataIn: 'D',
        ),
      ),
    )!;
    final liberty = LibertyCellSymbols(<String, LibertyCellSymbol>{
      'dlxtp': symbol,
    });
    expect(symbol.clockPins, isEmpty);
    expect(
      fanoutPinRoleOf('dlxtp', 'GATE', liberty: liberty),
      FanoutPinRole.enable,
    );
    expect(
      fanoutPinRoleOf('dlxtp', 'D', liberty: liberty),
      FanoutPinRole.data,
    );
  });

  test('a box with a clock : true pin: a clock by its data sheet, not its '
      'name', () {
    // A clock gate described by a statetable, with supply pins, whose clock
    // pin has a name the name rule would call data.
    final symbol = libertyCellSymbolFor(
      LibertyCell(
        name: 'gate_phi',
        ports: <LibertyPort>[_in('PHI'), _in('EN'), _out('GPHI')],
        clockPins: const <String>['PHI'],
        pgPins: const <String, String?>{
          'VDD': 'primary_power',
          'VSS': 'primary_ground',
        },
        hasOtherStorage: true,
      ),
    )!;
    expect(symbol.kind, CellKind.generic);
    expect(symbol.clockPins, isEmpty, reason: 'no clock wedge on a box');
    expect(symbol.roleClockPins, <String>{'PHI'});
    expect(symbol.hasStorageGroup, isFalse);
    final liberty = LibertyCellSymbols(<String, LibertyCellSymbol>{
      'gate_phi': symbol,
    });
    expect(roleOfPinName('PHI'), FanoutPinRole.data);
    expect(
      fanoutPinRoleOf('gate_phi', 'PHI', liberty: liberty),
      FanoutPinRole.clock,
    );
    expect(
      fanoutPinRoleOf('gate_phi', 'EN', liberty: liberty),
      FanoutPinRole.enable,
    );
  });

  group('sky130 integrated clock gates, from the PDK fixture', () {
    // sky130_fd_sc_hd__tt_025C_1v80.lib: dlclkp_1 is a
    // `clock_gating_integrated_cell : "latch_posedge"` described by a
    // `statetable ("CLK GATE","M0")`, with `pg_pin`s; its CLK is
    // `clock : "true"`, its GATE `clock : "false"` and
    // `clock_gate_enable_pin : "true"`. sdlclkp_1 adds the scan input SCE.
    late final library = LibertyParser.parseFile(
      'test/fixtures/liberty/pdk/sky130_fd_sc_hd/'
      'sky130_fd_sc_hd__tt_025C_1v80.lib.gz',
    );

    LibertyCellSymbols symbolsOf(String name) {
      final cell = library.cells.singleWhere((c) => c.name == name);
      return LibertyCellSymbols(<String, LibertyCellSymbol>{
        name: libertyCellSymbolFor(cell)!,
      });
    }

    test("dlclkp's CLK is a clock and GATE an enable; drawn as a box with "
        'no clock wedge', () {
      const name = 'sky130_fd_sc_hd__dlclkp_1';
      final liberty = symbolsOf(name);
      expect(liberty[name]!.kind, CellKind.generic);
      expect(liberty[name]!.clockPins, isEmpty);
      expect(
        fanoutPinRoleOf(name, 'CLK', liberty: liberty),
        FanoutPinRole.clock,
      );
      expect(
        fanoutPinRoleOf(name, 'GATE', liberty: liberty),
        FanoutPinRole.enable,
      );
    });

    test("sdlclkp's scan input SCE is data", () {
      const name = 'sky130_fd_sc_hd__sdlclkp_1';
      final liberty = symbolsOf(name);
      expect(
        fanoutPinRoleOf(name, 'CLK', liberty: liberty),
        FanoutPinRole.clock,
      );
      expect(
        fanoutPinRoleOf(name, 'SCE', liberty: liberty),
        FanoutPinRole.data,
      );
    });
  });
}
