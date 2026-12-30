// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/cell.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/net.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/netlist/port.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';

/// The ALU's file as [sourceRangeDesign]'s `src` attributes name it, under
/// its `srcRoot`.
const String kSourceRangeAluFile = 'rtl/alu.v';

/// The counter's file.
const String kSourceRangeCounterFile = 'rtl/counter.v';

Cell _cell(
  String name,
  String type,
  String? src,
  Map<String, (PortDirection, List<BitRef>)> pins,
) => Cell(
  name: name,
  type: type,
  parameters: const <String, String>{},
  attributes: <String, String>{'src': ?src},
  portDirections: <String, PortDirection>{
    for (final e in pins.entries) e.key: e.value.$1,
  },
  connections: <String, List<BitRef>>{
    for (final e in pins.entries) e.key: e.value.$2,
  },
);

List<BitRef> _bits(List<int> ids) => <BitRef>[for (final b in ids) NetBit(b)];

Net _net(String name, List<int> bits) =>
    Net(name: name, bits: _bits(bits), attributes: const <String, String>{});

Port _port(String name, PortDirection direction, List<int> bits) =>
    Port(name: name, direction: direction, bits: _bits(bits));

/// A two-module design with the `src` attributes a Yosys elaboration writes,
/// written by hand from the RTL it stands for (never captured from NetCrux).
/// The line numbers are the RTL's; the expected cells of every test are read
/// off this listing.
///
/// ```verilog
///  1 module alu(input clk, input [3:0] a, input [3:0] b, input sel,
///  2            output reg [3:0] q, output t);
///  3   wire [3:0] sum = a + b;               // add_sum   3.20-3.25
///  4   wire [3:0] diff =
///  5       a - b;                            // sub_diff  4.3-5.12
///  6   wire [3:0] pick = sel ? sum : diff;   // mux_pick  6.21-6.37
///  7
///  8   always @(posedge clk)                 // q_reg     8.3-9.16
///  9     q <= pick;
/// 10   wire t1 = a[0] & b[0];                // and_t     10.13-10.24 | 12.13-12.24
/// 11   // opt_merge folds t2 into t1's cell
/// 12   wire t2 = a[0] & b[0];
/// 13   assign t = t1 ^ t2;                   // xor_t     13.14-13.21
/// 14   counter u_cnt(.clk(clk));             // u_cnt     14.3-14.28
/// 15 endmodule
///
///  1 module counter(input clk);              // rtl/counter.v
///  2   reg [3:0] n;
///  3   always @(posedge clk) n <= n + 1;     // n_reg 3.3-3.36, inc 3.30-3.35
///  4 endmodule
/// ```
///
/// Two more cells of `alu` stand for what a real netlist also carries:
/// `techmap_and`, whose `src` is in Yosys's techmap library and covers lines
/// 1 to 200 of it (a tool source: it never matches), and `const_tie`, a cell
/// on line 13 with only constant connections, which the schematic does not
/// draw.
///
/// Bits: clk 1, a 2-5, b 6-9, sel 10, q 11-14, t 15, sum 16-19, diff 20-23,
/// pick 24-27, t1 28. In `counter`: clk 2, n 3-6, n+1 7-10.
NetlistModel sourceRangeDesign({String srcRoot = '/work'}) {
  final alu = '$srcRoot/$kSourceRangeAluFile';
  final counter = '$srcRoot/$kSourceRangeCounterFile';
  const i = PortDirection.input;
  const o = PortDirection.output;
  final aluModule = Module(
    name: 'alu',
    attributes: <String, String>{'top': '1', 'src': '$alu:1.1-15.10'},
    ports: <String, Port>{
      'clk': _port('clk', i, <int>[1]),
      'a': _port('a', i, <int>[2, 3, 4, 5]),
      'b': _port('b', i, <int>[6, 7, 8, 9]),
      'sel': _port('sel', i, <int>[10]),
      'q': _port('q', o, <int>[11, 12, 13, 14]),
      't': _port('t', o, <int>[15]),
    },
    cells: <String, Cell>{
      'add_sum': _cell('add_sum', r'$add', '$alu:3.20-3.25', {
        'A': (i, _bits(<int>[2, 3, 4, 5])),
        'B': (i, _bits(<int>[6, 7, 8, 9])),
        'Y': (o, _bits(<int>[16, 17, 18, 19])),
      }),
      'sub_diff': _cell('sub_diff', r'$sub', '$alu:4.3-5.12', {
        'A': (i, _bits(<int>[2, 3, 4, 5])),
        'B': (i, _bits(<int>[6, 7, 8, 9])),
        'Y': (o, _bits(<int>[20, 21, 22, 23])),
      }),
      'mux_pick': _cell('mux_pick', r'$mux', '$alu:6.21-6.37', {
        'A': (i, _bits(<int>[20, 21, 22, 23])),
        'B': (i, _bits(<int>[16, 17, 18, 19])),
        'S': (i, _bits(<int>[10])),
        'Y': (o, _bits(<int>[24, 25, 26, 27])),
      }),
      'q_reg': _cell('q_reg', r'$dff', '$alu:8.3-9.16', {
        'CLK': (i, _bits(<int>[1])),
        'D': (i, _bits(<int>[24, 25, 26, 27])),
        'Q': (o, _bits(<int>[11, 12, 13, 14])),
      }),
      'and_t': _cell('and_t', r'$and', '$alu:10.13-10.24|$alu:12.13-12.24', {
        'A': (i, _bits(<int>[2])),
        'B': (i, _bits(<int>[6])),
        'Y': (o, _bits(<int>[28])),
      }),
      'xor_t': _cell('xor_t', r'$xor', '$alu:13.14-13.21', {
        'A': (i, _bits(<int>[28])),
        'B': (i, _bits(<int>[28])),
        'Y': (o, _bits(<int>[15])),
      }),
      'u_cnt': _cell('u_cnt', 'counter', '$alu:14.3-14.28', {
        'clk': (i, _bits(<int>[1])),
      }),
      'techmap_and': _cell(
        'techmap_and',
        r'$_AND_',
        '/usr/share/yosys/techmap.v:1.1-200.10',
        {
          'A': (i, _bits(<int>[3])),
          'B': (i, _bits(<int>[7])),
          'Y': (o, _bits(<int>[29])),
        },
      ),
      'const_tie': _cell('const_tie', r'$and', '$alu:13.1-13.30', {
        'A': (i, const <BitRef>[ConstantBit(ConstantBitValue.zero)]),
        'B': (i, const <BitRef>[ConstantBit(ConstantBitValue.one)]),
        'Y': (o, const <BitRef>[ConstantBit(ConstantBitValue.zero)]),
      }),
    },
    nets: <String, Net>{
      'clk': _net('clk', <int>[1]),
      'a': _net('a', <int>[2, 3, 4, 5]),
      'b': _net('b', <int>[6, 7, 8, 9]),
      'sel': _net('sel', <int>[10]),
      'q': _net('q', <int>[11, 12, 13, 14]),
      't': _net('t', <int>[15]),
      'sum': _net('sum', <int>[16, 17, 18, 19]),
      'diff': _net('diff', <int>[20, 21, 22, 23]),
      'pick': _net('pick', <int>[24, 25, 26, 27]),
      't1': _net('t1', <int>[28]),
    },
  );
  final counterModule = Module(
    name: 'counter',
    attributes: <String, String>{'src': '$counter:1.1-4.10'},
    ports: <String, Port>{
      'clk': _port('clk', i, <int>[2]),
    },
    cells: <String, Cell>{
      'n_reg': _cell('n_reg', r'$dff', '$counter:3.3-3.36', {
        'CLK': (i, _bits(<int>[2])),
        'D': (i, _bits(<int>[7, 8, 9, 10])),
        'Q': (o, _bits(<int>[3, 4, 5, 6])),
      }),
      'inc': _cell('inc', r'$add', '$counter:3.30-3.35', {
        'A': (i, _bits(<int>[3, 4, 5, 6])),
        'B': (i, const <BitRef>[ConstantBit(ConstantBitValue.one)]),
        'Y': (o, _bits(<int>[7, 8, 9, 10])),
      }),
    },
    nets: <String, Net>{
      'clk': _net('clk', <int>[2]),
      'n': _net('n', <int>[3, 4, 5, 6]),
    },
  );
  return NetlistModel(
    creator: 'hand-written',
    modules: <String, Module>{'alu': aluModule, 'counter': counterModule},
  );
}
