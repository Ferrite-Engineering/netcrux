// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The designs a scope's schematic is checked over wherever it is built: on
// the calling isolate, on another isolate, or in steps between frames. Each
// exercises a different part of the module the schematic draws
// (schematicScopeModule): unconnected ports a cell's module declares, ports
// a Yosys cell declares, hidden cells, cell-library symbols with their supply
// pins taken away, registers with an initial value. And a text of each
// scope's graph and laid-out module, compared character for character.

import 'dart:convert';
import 'dart:io';

import 'package:crux_liberty/crux_liberty.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/liberty/liberty_cell_index.dart';
import 'package:netcrux/services/yosys/black_box_port_inference.dart';
import 'package:netcrux/services/yosys/chunked_yosys_json_reader.dart';
import 'package:netcrux/services/yosys/streaming_yosys_json_reader.dart';
import 'package:netcrux/services/yosys/yosys_json_parser.dart';

/// One design of the corpus, with the cell libraries it is drawn with.
class SchematicCorpusDesign {
  /// Pairs a design's [model] with its [liberty].
  const SchematicCorpusDesign(
    this.name,
    this.model, {
    this.liberty = LibertyCellSymbols.none,
  });

  /// What the design is called in a test's name.
  final String name;

  /// The netlist.
  final NetlistModel model;

  /// How its cell-library cells are drawn.
  final LibertyCellSymbols liberty;

  /// Every module of [model] with a cell or a port, by name: each is a
  /// scope a user can open.
  Iterable<Module> get scopes => model.modules.values.where(
    (m) => m.cells.isNotEmpty || m.ports.isNotEmpty,
  );

  /// The node that resolves to [module].
  static HierarchyNode nodeOf(Module module) =>
      HierarchyNode(path: const <String>[], moduleName: module.name);
}

/// The corpus, in a fixed order.
List<SchematicCorpusDesign> schematicCorpus() => <SchematicCorpusDesign>[
  SchematicCorpusDesign('a hand-built design', _handBuilt()),
  SchematicCorpusDesign('the fsm', _verilog('fsm')),
  SchematicCorpusDesign('the 4-bit adder', _verilog('adder4')),
  SchematicCorpusDesign('the case decoder', _caseDecoder()),
  SchematicCorpusDesign('serv on iCE40', _gz('serv_ice40/captured')),
  SchematicCorpusDesign('picorv32', _gz('picorv32/captured')),
  for (final design in const <String>['adder4', 'cdc_capture']) _sky130(design),
];

/// [graph] and the ELK input of [module] (the module the layout lays out)
/// as text: every cell with its kind, type, label, initial value and pins
/// (id, name, direction, face, tie, clock mark), every boundary port and
/// every edge with its id, ends and net, in their order.
String schematicScopeText(
  SchematicGraph graph,
  Module module, {
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
}) {
  final out = StringBuffer('module ${graph.moduleName}\n');
  for (final cell in graph.cells) {
    out.writeln(
      'cell ${cell.id} ${cell.kind.name} ${cell.type} '
      'label=${cell.label} init=${cell.initValue}',
    );
    for (final port in cell.ports) {
      out.writeln(
        '  pin ${port.id} ${port.name} ${port.direction.name} '
        '${port.side.name} ${port.tie.kind.name}:${port.tie.constantText} '
        'clock=${port.clock}',
      );
    }
  }
  for (final port in graph.boundaryPorts) {
    out.writeln(
      'port ${port.id} ${port.name} ${port.direction.name} ${port.width}',
    );
  }
  for (final edge in graph.edges) {
    out.writeln(
      'edge ${edge.id} ${edge.sourcePortId} ${edge.targetPortId} '
      '${edge.netId}',
    );
  }
  out
    ..writeln('layout input')
    ..writeln(prepareElkInput(ElkInputRequest(module, liberty: liberty)).json);
  return out.toString();
}

/// A model with a cell of a user module that leaves a declared port
/// unconnected, a Yosys cell that does the same, a memory-initialisation
/// cell and a cell on constants only (both hidden), and a register whose
/// output net carries an initial value.
NetlistModel _handBuilt() => NetlistModel.fromJson(<String, Object?>{
  'creator': 'hand-built',
  'modules': <String, Object?>{
    'leaf': const <String, Object?>{
      'attributes': <String, Object?>{},
      'ports': <String, Object?>{
        'a': <String, Object?>{
          'direction': 'input',
          'bits': <Object>[2],
        },
        'b': <String, Object?>{
          'direction': 'input',
          'bits': <Object>[3],
        },
        'y': <String, Object?>{
          'direction': 'output',
          'bits': <Object>[4],
        },
      },
      'cells': <String, Object?>{},
      'netnames': <String, Object?>{},
    },
    'top': <String, Object?>{
      'attributes': const <String, Object?>{'top': '00000001'},
      'ports': const <String, Object?>{
        'in': <String, Object?>{
          'direction': 'input',
          'bits': <Object>[2, 3],
        },
        'clk': <String, Object?>{
          'direction': 'input',
          'bits': <Object>[5],
        },
        'out': <String, Object?>{
          'direction': 'output',
          'bits': <Object>[6],
        },
      },
      'cells': <String, Object?>{
        'u_leaf': _cell(
          'leaf',
          <String, Object?>{
            'a': <Object>[2],
            'y': <Object>[7],
          },
          <String, Object?>{'a': 'input', 'y': 'output'},
        ),
        'u_add': _cell(
          r'$add',
          <String, Object?>{
            'A': <Object>[7],
            'Y': <Object>[8],
          },
          <String, Object?>{'A': 'input', 'Y': 'output'},
        ),
        'u_init': _cell(
          r'$meminit_v2',
          <String, Object?>{
            'ADDR': <Object>['0', '1'],
            'DATA': <Object>['1', '0'],
          },
          <String, Object?>{'ADDR': 'input', 'DATA': 'input'},
        ),
        'u_const': _cell(
          r'$and',
          <String, Object?>{
            'A': <Object>['1'],
            'B': <Object>['0'],
            'Y': <Object>['x'],
          },
          <String, Object?>{'A': 'input', 'B': 'input', 'Y': 'output'},
        ),
        'u_reg': _cell(
          r'$dff',
          <String, Object?>{
            'CLK': <Object>[5],
            'D': <Object>[8, 3],
            'Q': <Object>[6],
          },
          <String, Object?>{'CLK': 'input', 'D': 'input', 'Q': 'output'},
        ),
      },
      'netnames': const <String, Object?>{
        'q': <String, Object?>{
          'hide_name': 0,
          'bits': <Object>[6],
          'attributes': <String, Object?>{'init': '1'},
        },
        'w': <String, Object?>{
          'hide_name': 0,
          'bits': <Object>[7, 8],
          'attributes': <String, Object?>{},
        },
      },
    },
  },
});

Map<String, Object?> _cell(
  String type,
  Map<String, Object?> connections,
  Map<String, Object?> directions,
) => <String, Object?>{
  'hide_name': 0,
  'type': type,
  'parameters': const <String, Object?>{},
  'attributes': const <String, Object?>{},
  'port_directions': directions,
  'connections': connections,
};

NetlistModel _verilog(String name) => const YosysJsonParser().parse(
  File('test/fixtures/verilog/$name.expected.json').readAsStringSync(),
);

NetlistModel _caseDecoder() => NetlistModel.fromJson(
  jsonDecode(
        File(
          'test/fixtures/netlist/case_decoder/captured/'
          'case_decoder.netlist.json',
        ).readAsStringSync(),
      )
      as Map<String, Object?>,
);

NetlistModel _gz(String dir) {
  final name = dir.split('/').first;
  return const StreamingYosysJsonReader().parse(
    utf8.decode(
      gzip.decode(
        File(
          'test/fixtures/netlist/$dir/$name.netlist.json.gz',
        ).readAsBytesSync(),
      ),
    ),
  );
}

LibertyLibrary? _sky130Library;

/// A sky130 gate-level design, drawn with the library's symbols: its cells'
/// supply pins are unconnected, so the module the schematic draws differs
/// from the design's own.
SchematicCorpusDesign _sky130(String design) {
  final library = _sky130Library ??= LibertyParser.parseFile(
    'test/fixtures/liberty/pdk/sky130_fd_sc_hd/'
    'sky130_fd_sc_hd__tt_025C_1v80.lib.gz',
  );
  final model = inferBlackBoxPorts(
    ChunkedYosysJsonReader.parseFile(
      'test/fixtures/gate_level/sky130_fd_sc_hd/$design.json',
    ),
  ).model;
  return SchematicCorpusDesign(
    'sky130 $design, with its cell library',
    model,
    liberty: LibertyCellIndex(<LibertyLibrary>[library]).symbolsFor(model),
  );
}

/// A flat design, module `chain`, of [n] inverters in series,
/// `in` → u_0 → … → `out`: n cells and n + 1 nets, each net one edge.
NetlistModel inverterChain(int n) => NetlistModel.fromJson(<String, Object?>{
  'creator': 'Yosys test',
  'modules': <String, Object?>{
    'chain': <String, Object?>{
      'attributes': const <String, Object?>{'top': '1'},
      'ports': <String, Object?>{
        'in': const <String, Object?>{
          'direction': 'input',
          'bits': <Object>[2],
        },
        'out': <String, Object?>{
          'direction': 'output',
          'bits': <Object>[2 + n],
        },
      },
      'cells': <String, Object?>{
        for (var i = 0; i < n; i++)
          'u_$i': <String, Object?>{
            'hide_name': 0,
            'type': r'$not',
            'parameters': const <String, Object?>{},
            'attributes': const <String, Object?>{},
            'port_directions': const <String, Object?>{
              'A': 'input',
              'Y': 'output',
            },
            'connections': <String, Object?>{
              'A': <Object>[2 + i],
              'Y': <Object>[3 + i],
            },
          },
      },
      'netnames': <String, Object?>{
        for (var i = 0; i <= n; i++)
          'w_$i': <String, Object?>{
            'hide_name': 0,
            'bits': <Object>[2 + i],
            'attributes': const <String, Object?>{},
          },
      },
    },
  },
});
