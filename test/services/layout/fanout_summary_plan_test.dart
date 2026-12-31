// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// High-fanout nets: a net with more sinks than the limit routes its first
// sinks in natural name order and gathers the rest into summary boxes. These
// tests hold the decision (which nets, which sinks, which boxes) to
// expectations derived by hand from the fixtures built here, never from the
// planner's own output.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/fanout_pin_role.dart';
import 'package:netcrux/services/layout/fanout_summary_plan.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';

import '../../helpers/elk_ffi_library_gate.dart';

/// One sink of the test net: a cell [name] of [type] whose pin [pin] is on
/// the net.
typedef _Sink = ({String name, String type, String pin});

/// A module whose input port `clk` (net 2) drives [sinks], each a cell with
/// that one input pin and an output `Q` on a net of its own that nothing
/// reads.
Module _net(List<_Sink> sinks) {
  final model = NetlistModel.fromJson(<String, Object?>{
    'creator': 'Yosys test',
    'modules': <String, Object?>{
      'top': <String, Object?>{
        'attributes': const <String, Object?>{'top': '1'},
        'ports': const <String, Object?>{
          'clk': <String, Object?>{
            'direction': 'input',
            'bits': <Object>[2],
          },
        },
        'cells': <String, Object?>{
          for (final (i, sink) in sinks.indexed)
            sink.name: <String, Object?>{
              'type': sink.type,
              'port_directions': <String, Object?>{
                sink.pin: 'input',
                'Q': 'output',
              },
              'connections': <String, Object?>{
                sink.pin: <Object>[2],
                'Q': <Object>[100 + i],
              },
            },
        },
        'netnames': const <String, Object?>{},
      },
    },
  });
  return schematicScopeModule(model, model.modules['top']!);
}

/// [count] `$dff` sinks named `ff1` to `ff<count>`, on their `CLK` pins.
List<_Sink> _flops(int count) => <_Sink>[
  for (var i = 1; i <= count; i++) (name: 'ff$i', type: r'$dff', pin: 'CLK'),
];

/// The sink pins of the routed wires in [input], in input order.
List<String> _routedSinks(Map<String, Object?> input) => <String>[
  for (final edge
      in (input['edges']! as List<Object?>).cast<Map<String, Object?>>())
    if ((edge['id']! as String).startsWith('e_'))
      ((edge['targets']! as List<Object?>).single! as String),
];

void main() {
  group('compareNatural', () {
    test('digit runs compare by value, the rest by code unit', () {
      final names = <String>['ff10', 'ff2', 'ff1', 'ff02', 'fg1', 'ff', 'ff1a']
        ..sort(compareNatural);
      // By hand: "ff" is a prefix of all; then 1 < 1a < 02 = 2 (02 before 2
      // by the plain-order tie-break, "0" < "2") < 10; "fg1" after every
      // "ff".
      expect(names, <String>[
        'ff',
        'ff1',
        'ff1a',
        'ff02',
        'ff2',
        'ff10',
        'fg1',
      ]);
    });

    test('long digit runs do not overflow', () {
      expect(
        compareNatural('q99999999999999999999', 'q100000000000000000000'),
        lessThan(0),
      );
    });
  });

  group('hierarchicalPrefixOf', () {
    test(r'reads the submodule path before the last dot and any $', () {
      expect(hierarchicalPrefixOf('u_core.u_alu.q_reg'), 'u_core.u_alu');
      expect(
        hierarchicalPrefixOf(r'u_core.u_alu.$and$alu.v:42$7'),
        'u_core.u_alu',
      );
      expect(hierarchicalPrefixOf(r'$and$alu.v:42$7'), '');
      expect(hierarchicalPrefixOf('q_reg'), '');
      expect(hierarchicalPrefixOf(r'\u_core.q'), 'u_core');
    });

    test('reads the instance path of a name Yosys flatten generated', () {
      // The names exactly as Yosys 0.70+post (git sha1 0c11ea098be) writes
      // them for `read_verilog; hierarchy; proc; flatten; write_json` of a
      // flop in leaf u_s inside u_a, and one in leaf u_b: `$flatten`, then
      // each instance as `\name.`, then the local generated name.
      expect(hierarchicalPrefixOf(r'$flatten\u_a.\u_s.$procdff$2'), 'u_a.u_s');
      expect(hierarchicalPrefixOf(r'$flatten\u_b.$procdff$2'), 'u_b');
      // The local name may carry a source file name with a dot.
      expect(
        hierarchicalPrefixOf(r'$flatten\u_b.$and$alu.v:42$7'),
        'u_b',
      );
      // An instance inside a generate block is named `\gen[0].u_s`.
      expect(
        hierarchicalPrefixOf(r'$flatten\u_a.\gen[0].u_s.$procdff$2'),
        'u_a.gen[0].u_s',
      );
      // A scope's own generated name is not flattened.
      expect(hierarchicalPrefixOf(r'$procdff$4'), '');
    });
  });

  group('fanoutPinRoleOf', () {
    test('Yosys storage cells by their port names', () {
      expect(fanoutPinRoleOf(r'$dff', 'CLK'), FanoutPinRole.clock);
      expect(fanoutPinRoleOf(r'$adff', 'ARST'), FanoutPinRole.reset);
      expect(fanoutPinRoleOf(r'$sdff', 'SRST'), FanoutPinRole.reset);
      expect(fanoutPinRoleOf(r'$dffsr', 'CLR'), FanoutPinRole.reset);
      expect(fanoutPinRoleOf(r'$dffe', 'EN'), FanoutPinRole.enable);
      expect(fanoutPinRoleOf(r'$dlatch', 'EN'), FanoutPinRole.enable);
      expect(fanoutPinRoleOf(r'$dff', 'D'), FanoutPinRole.data);
      expect(fanoutPinRoleOf(r'$_DFF_PN0_', 'C'), FanoutPinRole.clock);
      expect(fanoutPinRoleOf(r'$_DFF_PN0_', 'R'), FanoutPinRole.reset);
      expect(fanoutPinRoleOf(r'$_DFFE_PP_', 'E'), FanoutPinRole.enable);
      expect(fanoutPinRoleOf(r'$mem_v2', 'RD_CLK'), FanoutPinRole.clock);
      expect(fanoutPinRoleOf(r'$mem_v2', 'WR_EN'), FanoutPinRole.enable);
    });

    test('a select is data on a Yosys mux, never a reset', () {
      expect(fanoutPinRoleOf(r'$mux', 'S'), FanoutPinRole.data);
      expect(fanoutPinRoleOf(r'$_MUX_', 'S'), FanoutPinRole.data);
      expect(fanoutPinRoleOf(r'$pmux', 'S'), FanoutPinRole.data);
    });

    test('a cell-library cell answers from its data sheet first', () {
      const liberty = LibertyCellSymbols(<String, LibertyCellSymbol>{
        'dfrtp': LibertyCellSymbol(
          kind: CellKind.flipFlop,
          clockPins: <String>{'CLK'},
          roleClockPins: <String>{'CLK'},
          resetPins: <String>{'RESET_B'},
          hasStorageGroup: true,
        ),
        'edfxtp': LibertyCellSymbol(
          kind: CellKind.flipFlop,
          clockPins: <String>{'CLK'},
          roleClockPins: <String>{'CLK'},
          enablePins: <String>{'DE'},
          hasStorageGroup: true,
        ),
        // A flip-flop whose storage group reads no pin called EN: its data
        // sheet names every pin its storage reads, so EN is data.
        'odd_ff': LibertyCellSymbol(
          kind: CellKind.flipFlop,
          clockPins: <String>{'CK'},
          roleClockPins: <String>{'CK'},
          hasStorageGroup: true,
        ),
        // An integrated clock gate: a box with a clock pin and no storage
        // group (a statetable).
        'icg': LibertyCellSymbol(
          kind: CellKind.generic,
          roleClockPins: <String>{'CLK'},
          powerPins: <String>{'VPWR'},
        ),
        'mux2': LibertyCellSymbol(kind: CellKind.mux),
      });
      expect(
        fanoutPinRoleOf('odd_ff', 'EN', liberty: liberty),
        FanoutPinRole.data,
      );
      expect(
        fanoutPinRoleOf('icg', 'CLK', liberty: liberty),
        FanoutPinRole.clock,
      );
      // No storage group: the other pins answer by name.
      expect(
        fanoutPinRoleOf('icg', 'GATE', liberty: liberty),
        FanoutPinRole.enable,
      );
      expect(
        fanoutPinRoleOf('dfrtp', 'CLK', liberty: liberty),
        FanoutPinRole.clock,
      );
      expect(
        fanoutPinRoleOf('dfrtp', 'RESET_B', liberty: liberty),
        FanoutPinRole.reset,
      );
      expect(
        fanoutPinRoleOf('edfxtp', 'DE', liberty: liberty),
        FanoutPinRole.enable,
      );
      // A name that sounds like a role is data when the data sheet says so.
      expect(
        fanoutPinRoleOf('mux2', 'S', liberty: liberty),
        FanoutPinRole.data,
      );
      expect(
        fanoutPinRoleOf('dfrtp', 'D', liberty: liberty),
        FanoutPinRole.data,
      );
    });

    test('any other cell by the pin name, never a single letter', () {
      expect(fanoutPinRoleOf('core', 'clk_i'), FanoutPinRole.clock);
      expect(fanoutPinRoleOf('core', 'sys_clk'), FanoutPinRole.clock);
      expect(fanoutPinRoleOf('core', 'rst_ni'), FanoutPinRole.reset);
      expect(fanoutPinRoleOf('core', 'resetn'), FanoutPinRole.reset);
      expect(fanoutPinRoleOf('core', 'en'), FanoutPinRole.enable);
      expect(fanoutPinRoleOf('core', 'wr_en'), FanoutPinRole.enable);
      expect(fanoutPinRoleOf('core', 'first'), FanoutPinRole.data);
      expect(fanoutPinRoleOf('core', 'S'), FanoutPinRole.data);
      expect(fanoutPinRoleOf('core', 'C'), FanoutPinRole.data);
      expect(fanoutPinRoleOf('core', 'data_in'), FanoutPinRole.data);
    });
  });

  group('buildElkLayoutParts', () {
    test('32 sinks at the limit of 32 are all routed, with no box', () {
      final (:input, :banks, :fanouts) = buildElkLayoutParts(
        _net(_flops(32)),
        fanout: const FanoutSummaryOptions(),
      );
      expect(fanouts, isEmpty);
      expect(_routedSinks(input), hasLength(32));
    });

    test('33 sinks route the first 32 in natural order and box the last', () {
      final (:input, banks: _, :fanouts) = buildElkLayoutParts(
        _net(_flops(33)),
        fanout: const FanoutSummaryOptions(),
      );
      // Natural order puts ff33 last; plain string order would have hidden
      // ff9.
      expect(_routedSinks(input).toSet(), <String>{
        for (var i = 1; i <= 32; i++) 'ff$i:CLK',
      });
      expect(fanouts, hasLength(1));
      final stack = fanouts.single;
      expect(stack.driverPortId, 'port:clk');
      expect(stack.summaries, hasLength(1));
      final box = stack.summaries.single;
      expect(box.groupBy, FanoutGroupBy.cellType);
      expect(box.groupKey, r'$dff');
      expect(box.sinkPortIds, <String>['ff33:CLK']);
      expect(box.count, 1);
      // The stack is one node with one wire from the driver.
      final children = (input['children']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final node = children.singleWhere((c) => c['id'] == stack.nodeId);
      expect(node['height'], fanoutSummaryBoxHeight);
      final edges = (input['edges']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final wire = edges.singleWhere((e) => e['id'] == stack.wireId);
      expect(wire['sources'], <String>['port:clk']);
      expect(wire['targets'], <String>[stack.inputPortId]);
    });

    test('0 turns boxes off: the input is what it was before them', () {
      final module = _net(_flops(33));
      // The default is off.
      final (:input, banks: _, :fanouts) = buildElkLayoutParts(module);
      expect(fanouts, isEmpty);
      // 33 wires are over the 32-wire cap: the net is left unrouted whole.
      expect(_routedSinks(input), isEmpty);
      expect(jsonEncode(input), jsonEncode(buildElkInput(module)));
      // The same net at 32 sinks is routed as it always was.
      expect(_routedSinks(buildElkInput(_net(_flops(32)))), hasLength(32));
    });

    test('a net under the limit keeps its input byte for byte', () {
      final module = _net(_flops(20));
      expect(
        jsonEncode(
          buildElkInput(module, fanout: const FanoutSummaryOptions()),
        ),
        jsonEncode(buildElkInput(module)),
      );
    });

    test('grouping by cell type: one box per type, types in natural order', () {
      final sinks = <_Sink>[
        for (var i = 1; i <= 10; i++)
          (name: 'r$i', type: i.isEven ? r'$sdff' : r'$adff', pin: 'CLK'),
      ];
      final (input: _, banks: _, :fanouts) = buildElkLayoutParts(
        _net(sinks),
        fanout: const FanoutSummaryOptions(limit: 2),
      );
      // Drawn: r1, r2. Hidden: r3..r10, odd ones $adff, even ones $sdff.
      final boxes = fanouts.single.summaries;
      expect(boxes.map((b) => b.groupKey), <String>[r'$adff', r'$sdff']);
      expect(boxes[0].sinkPortIds, <String>[
        'r3:CLK',
        'r5:CLK',
        'r7:CLK',
        'r9:CLK',
      ]);
      expect(boxes[1].sinkPortIds, <String>[
        'r4:CLK',
        'r6:CLK',
        'r8:CLK',
        'r10:CLK',
      ]);
      expect(boxes.map((b) => b.index), <int>[0, 1]);
    });

    test('grouping by module: the scope first, then submodules', () {
      final sinks = <_Sink>[
        for (var i = 0; i < 6; i++)
          (name: 'u_b.q$i', type: r'$dff', pin: 'CLK'),
        for (var i = 0; i < 6; i++)
          (name: 'u_a.q$i', type: r'$dff', pin: 'CLK'),
        for (var i = 0; i < 3; i++) (name: 'q$i', type: r'$dff', pin: 'CLK'),
      ];
      final (input: _, banks: _, :fanouts) = buildElkLayoutParts(
        _net(sinks),
        fanout: const FanoutSummaryOptions(
          limit: 2,
          groupBy: FanoutGroupBy.module,
        ),
      );
      // Natural order: q0 q1 q2 u_a.q0..u_a.q5 u_b.q0..u_b.q5. Drawn: q0, q1.
      final boxes = fanouts.single.summaries;
      expect(boxes.map((b) => b.groupKey), <String>['', 'u_a', 'u_b']);
      expect(boxes.map((b) => b.count), <int>[1, 6, 6]);
      expect(boxes.first.sinkPortIds, <String>['q2:CLK']);
    });

    test('grouping by module reads a design Yosys flattened', () {
      // test/fixtures/netlist/flatten_fanout/captured: clk reaches two flops
      // in each leaf instance (u_a.u_s, u_a.u_t, u_b.u_s, u_b.u_t, u_c) and
      // one flop r in the top module, elaborated with `proc; flatten`.
      final model = NetlistModel.fromJson(
        jsonDecode(
              File(
                'test/fixtures/netlist/flatten_fanout/captured/'
                'flatten_fanout.netlist.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>,
      );
      final module = schematicScopeModule(
        model,
        model.modules['flatten_fanout']!,
      );
      final (input: _, banks: _, :fanouts) = buildElkLayoutParts(
        module,
        fanout: const FanoutSummaryOptions(
          limit: 2,
          groupBy: FanoutGroupBy.module,
        ),
      );
      // By hand: every `$flatten...` name sorts before the top's own
      // `$procdff...` ("f" < "p"), and u_a.u_s first of those, so its two
      // flops are drawn. The other nine are boxed: the top's r (the scope),
      // then one box per leaf instance in natural order.
      final boxes = fanouts.single.summaries;
      expect(boxes.map((b) => b.groupKey), <String>[
        '',
        'u_a.u_t',
        'u_b.u_s',
        'u_b.u_t',
        'u_c',
      ]);
      expect(boxes.map((b) => b.count), <int>[1, 2, 2, 2, 2]);
    });

    test('grouping by pin role: clock, reset, enable, data', () {
      const pins = <String>['D', 'EN', 'ARST', 'CLK'];
      final sinks = <_Sink>[
        for (var i = 0; i < 12; i++)
          (name: 'f$i', type: r'$adffe', pin: pins[i % 4]),
      ];
      final (input: _, banks: _, :fanouts) = buildElkLayoutParts(
        _net(sinks),
        fanout: const FanoutSummaryOptions(
          limit: 4,
          groupBy: FanoutGroupBy.pinRole,
        ),
      );
      // Drawn: f0..f3. Hidden: f4..f11; f4 D, f5 EN, f6 ARST, f7 CLK, ...
      final boxes = fanouts.single.summaries;
      expect(boxes.map((b) => b.pinRole), <FanoutPinRole>[
        FanoutPinRole.clock,
        FanoutPinRole.reset,
        FanoutPinRole.enable,
        FanoutPinRole.data,
      ]);
      expect(boxes[0].sinkPortIds, <String>['f7:CLK', 'f11:CLK']);
      expect(boxes[1].sinkPortIds, <String>['f6:ARST', 'f10:ARST']);
      expect(boxes[2].sinkPortIds, <String>['f5:EN', 'f9:EN']);
      expect(boxes[3].sinkPortIds, <String>['f4:D', 'f8:D']);
    });

    test('the grouping changes the input, so a cached layout never serves '
        'another grouping', () {
      String input(FanoutGroupBy groupBy) => jsonEncode(
        buildElkInput(
          _net(_flops(40)),
          fanout: FanoutSummaryOptions(groupBy: groupBy),
        ),
      );
      // Every hidden sink is a $dff clock in the scope: one box each way,
      // with the same count, yet three different inputs.
      expect(
        <String>{
          input(FanoutGroupBy.cellType),
          input(FanoutGroupBy.module),
          input(FanoutGroupBy.pinRole),
        },
        hasLength(3),
      );
    });

    test("a cone view plans the cone's wires of a net the scope finds "
        'too wide', () {
      final module = _net(_flops(40));
      final all = buildElkLayoutParts(
        module,
        fanout: const FanoutSummaryOptions(),
      );
      expect(all.fanouts, hasLength(1));
      // The cone holds ten of the forty sinks: under the limit, all routed.
      final cone = buildElkLayoutParts(
        module,
        fanout: const FanoutSummaryOptions(),
        only: ElkSubgraph(
          cellIds: <String>{for (var i = 1; i <= 10; i++) 'ff$i'},
          boundaryPortIds: const <String>{'port:clk'},
          edgeIds: <String>{for (var k = 0; k < 10; k++) 'e_2_$k'},
        ),
      );
      expect(cone.fanouts, isEmpty);
      expect(_routedSinks(cone.input), hasLength(10));
      // Off, the same cone draws the net as global, as before.
      final off = buildElkLayoutParts(
        module,
        only: ElkSubgraph(
          cellIds: <String>{for (var i = 1; i <= 10; i++) 'ff$i'},
          boundaryPortIds: const <String>{'port:clk'},
          edgeIds: <String>{for (var k = 0; k < 10; k++) 'e_2_$k'},
        ),
      );
      expect(_routedSinks(off.input), isEmpty);
    });

    test('selector banks still form, and their cells join no box', () {
      final model = NetlistModel.fromJson(
        jsonDecode(
              File(
                'test/fixtures/netlist/case_decoder/captured/'
                'case_decoder.netlist.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>,
      );
      final module = schematicScopeModule(
        model,
        model.modules['case_decoder']!,
      );
      final off = buildElkLayoutInput(module);
      final on = buildElkLayoutParts(
        module,
        fanout: const FanoutSummaryOptions(),
      );
      expect(on.banks, hasLength(off.banks.length));
      expect(on.banks.single.cells, hasLength(64));
      expect(on.banks.single.input, isNotNull);
      final bankCells = {for (final c in on.banks.single.cells) c.id};
      for (final stack in on.fanouts) {
        for (final summary in stack.summaries) {
          for (final sink in summary.sinkPortIds) {
            expect(bankCells, isNot(contains(sink.split(':').first)));
          }
        }
      }
    });
  });

  group('expandFanoutStacks', () {
    FanoutStack stack() {
      final (input: _, banks: _, :fanouts) = buildElkLayoutParts(
        _net(<_Sink>[
          for (var i = 1; i <= 6; i++)
            (name: 'r$i', type: i.isEven ? r'$sdff' : r'$adff', pin: 'CLK'),
        ]),
        fanout: const FanoutSummaryOptions(limit: 2),
      );
      return fanouts.single;
    }

    test('places each box in its stack and routes it from the stack wire', () {
      final s = stack();
      final layout = NetlistLayout(
        nodes: <NodePosition>[
          NodePosition(
            id: s.nodeId,
            bounds: BoundingBox(
              x: 100,
              y: 50,
              width: s.width.toDouble(),
              height: s.height.toDouble(),
            ),
          ),
        ],
        edges: <EdgeRoute>[
          EdgeRoute(
            id: s.wireId,
            points: const <LayoutPoint>[
              LayoutPoint(10, 60),
              LayoutPoint(96, 60),
            ],
          ),
        ],
        bounds: const BoundingBox(x: 0, y: 0, width: 300, height: 200),
      );
      final expanded = expandFanoutStacks(layout, <FanoutStack>[s]);
      expect(expanded.fanoutSummaries, s.summaries);
      expect(expanded.dashedNetIds, <int>{2});
      // By hand: boxes 120 x 24, 8 apart, right of a 16-unit gap.
      final first = expanded.findNode('fanout:2:0')!;
      final second = expanded.findNode('fanout:2:1')!;
      expect(
        first.bounds,
        const BoundingBox(x: 116, y: 50, width: 120, height: 24),
      );
      expect(
        second.bounds,
        const BoundingBox(x: 116, y: 82, width: 120, height: 24),
      );
      expect(expanded.findNode(s.nodeId), isNull);
      // The second box's wire: the engine's wire, the trunk at x 108 down to
      // the box's middle at y 94, into the pin at x 112.
      final route = expanded.findEdge('e_2_fanout1')!;
      expect(route.points, const <LayoutPoint>[
        LayoutPoint(10, 60),
        LayoutPoint(96, 60),
        LayoutPoint(108, 60),
        LayoutPoint(108, 94),
        LayoutPoint(112, 94),
      ]);
      expect(route.netId, 2);
      expect(expanded.findEdge(s.wireId), isNull);
      expect(expanded.findFanoutSummaryOfWire('e_2_fanout1'), s.summaries[1]);
    });

    test('a result without the stack fails rather than drop the boxes', () {
      final s = stack();
      const layout = NetlistLayout(
        nodes: <NodePosition>[],
        edges: <EdgeRoute>[],
        bounds: BoundingBox(x: 0, y: 0, width: 1, height: 1),
      );
      expect(
        () => expandFanoutStacks(layout, <FanoutStack>[s]),
        throwsA(isA<LayoutException>()),
      );
    });
  });

  test('the native engine lays out the boxes and the routed sinks', () async {
    if (!requireElkFfiLibrary()) return;
    final service = ElkLayoutService(solverFactory: NativeElkSolver.open);
    addTearDown(service.dispose);
    final layout = await service.layout(
      _net(_flops(40)),
      fanout: const FanoutSummaryOptions(),
    );
    expect(layout.fanoutSummaries, hasLength(1));
    final box = layout.fanoutSummaries.single;
    expect(box.count, 8);
    expect(box.sinkPortIds.first, 'ff33:CLK');
    expect(layout.findNode(box.id), isNotNull);
    expect(layout.findEdge(box.wireId)!.points.length, greaterThanOrEqualTo(2));
    expect(layout.dashedNetIds, <int>{2});
    // The 32 routed sinks have their own wires; the hidden ones none.
    for (var k = 0; k < 40; k++) {
      final id = 'e_2_$k';
      final route = layout.findEdge(id);
      if (box.edgeIds.contains(id)) {
        expect(route, isNull, reason: id);
      } else {
        expect(route, isNotNull, reason: id);
      }
    }
  });
}
