// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';

// The pin-role rule a high-fanout summary groups sinks by
// (`FanoutGroupBy.pinRole`). Three sources, the first that knows the cell
// decides:
//
//  1. A cell-library cell (one in the design's Liberty symbol table) answers
//     from its data sheet first, whatever it is drawn as: its clock pins
//     (`clock : true`, or read by the `ff` group's `clocked_on`; a latch's
//     enable marked `clock : true` is an enable), its reset pins (read by
//     `clear` or `preset`), its enable pins (a latch's `enable`, or a
//     flip-flop input with an enable name that `next_state` reads). An
//     integrated clock gate, drawn as a box, has its `CLK` as a clock. Any
//     other pin of a cell with a single `ff` or `latch` group is data, even
//     when its name sounds like a role, since that group names every pin
//     its storage reads. A cell without one (a gate, or a cell described by
//     a `statetable`, such as sky130's `dlclkp` clock gate) answers for its
//     other pins by name, as in 3: `dlclkp`'s `GATE` is an enable, and a
//     library mux's select `S` is data (single letters never count).
//     The symbol table holds only the cells drawn as something other than
//     a plain box or that have supply pins (`libertyCellSymbolFor`); a box
//     with no `pg_pin`, such as ASAP7's `ICGx`, is not in it and answers by
//     name throughout (`CLK` clock, `ENA` enable).
//  2. A Yosys internal cell (`$...`) answers from the port names Yosys
//     gives its storage cells: `CLK`, `C` (clock); `ARST`, `SRST`, `SET`,
//     `CLR`, `R`, `S` (reset); `EN`, `E`, `ALOAD`, `L` (enable); and the
//     memory ports' `RD_`/`WR_` forms of them. Single-letter names count
//     only on storage cells (`$_DFF_*`, `$_SR_*`, ...), since `$mux` and
//     `$_MUX_` call their select `S`. Every other pin is data.
//  3. Any other cell (a module instance, a black box) answers from the
//     pin's name by [roleOfPinName], which never reads a single letter.

/// The Yosys internal port names that are clocks on a storage cell.
const Set<String> _yosysClockPorts = <String>{
  'CLK',
  'RD_CLK',
  'WR_CLK',
  'C',
};

/// The Yosys internal port names that are resets, sets or clears on a
/// storage cell.
const Set<String> _yosysResetPorts = <String>{
  'ARST',
  'SRST',
  'RD_ARST',
  'RD_SRST',
  'SET',
  'CLR',
  'R',
  'S',
};

/// The Yosys internal port names that are enables on a storage cell.
const Set<String> _yosysEnablePorts = <String>{
  'EN',
  'RD_EN',
  'WR_EN',
  'E',
  'ALOAD',
  'L',
};

/// The role pin [portName] of a cell of [cellType] plays, by the rule at
/// the top of this file. [liberty] holds the cell-library descriptions.
FanoutPinRole fanoutPinRoleOf(
  String cellType,
  String portName, {
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
}) {
  final library = liberty[cellType];
  if (library != null) {
    if (library.clockPins.contains(portName) ||
        library.roleClockPins.contains(portName)) {
      return FanoutPinRole.clock;
    }
    if (library.resetPins.contains(portName)) return FanoutPinRole.reset;
    if (library.enablePins.contains(portName)) return FanoutPinRole.enable;
    if (library.hasStorageGroup) return FanoutPinRole.data;
    return roleOfPinName(portName);
  }
  if (cellType.startsWith(r'$')) {
    if (!isYosysStorageCellType(cellType)) return FanoutPinRole.data;
    if (_yosysClockPorts.contains(portName)) return FanoutPinRole.clock;
    if (_yosysResetPorts.contains(portName)) return FanoutPinRole.reset;
    if (_yosysEnablePorts.contains(portName)) return FanoutPinRole.enable;
    return FanoutPinRole.data;
  }
  return roleOfPinName(portName);
}

/// Whether [cellType] is a Yosys internal cell that stores state: a
/// flip-flop, latch or set-reset cell of the word-level (`$dff`, `$adffe`,
/// `$dlatch`, `$sr`) or gate-level (`$_DFF_P_`, `$_DLATCH_N_`, `$_SR_PP_`)
/// library, or a memory (`$mem_v2`, `$memrd`, `$memwr`).
bool isYosysStorageCellType(String cellType) {
  if (!cellType.startsWith(r'$')) return false;
  final name = cellType.toLowerCase();
  return name.contains('dff') ||
      name.contains('dlatch') ||
      name == r'$sr' ||
      name.startsWith(r'$_sr_') ||
      name.startsWith(r'$mem');
}

/// The role a pin named [name] plays on a cell nothing else describes:
///
/// * clock: `clk`, `clock`, `ck`, `cp`, `gclk`, or a name that starts with
///   `clk_` or ends with `_clk` or `clk` preceded by a separator or digit
///   (`clk_i`, `sys_clk`, `clk0`);
/// * reset: a name with `rst`, `arst`, `srst` or `reset` at its start or
///   after an underscore (`rst_ni`, `sys_rst`, `resetn`, never `first`), or
///   `clr`, `clear`,
///   `preset`, `pre`, `rn`, `sn`, `rb`, `sb`, `cdn`, `sdn`, `set_n`,
///   `set_b` (each with an optional `_n`, `_b` or `_i` suffix);
/// * enable: [isEnablePinName];
/// * data: anything else, single letters included.
///
/// Case is ignored.
FanoutPinRole roleOfPinName(String name) {
  final lower = name.toLowerCase();
  if (_clockName.hasMatch(lower)) return FanoutPinRole.clock;
  if (_resetName.hasMatch(lower)) return FanoutPinRole.reset;
  if (isEnablePinName(name)) return FanoutPinRole.enable;
  return FanoutPinRole.data;
}

/// Whether [name] is an enable pin's name: `en`, `ena`, `enable`, `ce`,
/// `cen`, `de`, `gate`, `we`, `wen`, `re`, `ren` (each with an optional
/// `_n`, `_b` or `_i` suffix), or a name that ends with `_en`, `_ena`,
/// `_ce` or contains `enable`. Case is ignored. Single letters never count.
bool isEnablePinName(String name) => _enableName.hasMatch(name.toLowerCase());

final RegExp _clockName = RegExp(
  r'^(clk|clock|ck|cp|gclk)$|^clk_|_clk$|^clk\d+$|^clock_|_clock$',
);

final RegExp _resetName = RegExp(
  '(^|_)[as]?rst|(^|_)reset'
  r'|^(clr|clear|preset|pre|rn|sn|rb|sb|cdn|sdn|set_n|set_b)(_?n|_?b|_?i)?$',
);

final RegExp _enableName = RegExp(
  r'^(en|ena|enable|ce|cen|de|gate|we|wen|re|ren)(_?n|_?b|_?i)?$'
  r'|_en$|_ena$|_ce$|enable',
);
