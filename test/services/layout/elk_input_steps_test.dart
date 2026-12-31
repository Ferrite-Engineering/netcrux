// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The ELK input build as steps, and the scope's net-edge enumeration it reads.
// On the web `ElkLayoutPrep.sliced` ran `buildElkLayoutInput` as one step, and
// a cone view's input walked the whole scope's cells for the enumeration
// however small the cone. These tests hold the stepped build to the whole
// build's exact input, hold it to many short steps, and hold the enumeration
// to being made once per module.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/schematic/net_edge_enumeration.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/work_steps.dart';

/// A flat module of [n] inverters in series, `in` -> u_0 -> ... -> `out`.
NetlistModel _model(int n) {
  return NetlistModel.fromJson(<String, Object?>{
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
              'parameters': <String, Object?>{},
              'attributes': <String, Object?>{},
              'port_directions': <String, Object?>{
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
              'attributes': <String, Object?>{},
            },
        },
      },
    },
  });
}

Module _chain(int n) => _model(n).modules['chain']!;

/// The cone of cells `u_[from]` to `u_[to]` of a [_chain]: their wires and
/// the cells between them.
ElkSubgraph _cone(int from, int to) => ElkSubgraph(
  cellIds: <String>{for (var i = from; i <= to; i++) 'u_$i'},
  boundaryPortIds: const <String>{},
  edgeIds: <String>{for (var i = from; i < to; i++) 'e_${3 + i}_0'},
);

String _text(ElkLayoutParts parts) => jsonEncode(parts.input);

void main() {
  setUp(() => wholeModuleNetEdgeWalks = 0);

  group('buildElkLayoutPartsSteps', () {
    test('a large scope is built in many steps, none of them the whole', () {
      final module = _chain(2600);
      // The enumeration's own steps, which the build runs first.
      var enumerationSteps = 0;
      for (final _ in enumerateNetEdgesSteps(
        _chain(2600),
        WorkStepResult<List<NetEdges>>(),
      )) {
        enumerationSteps++;
      }
      final result = WorkStepResult<ElkLayoutParts>();
      var steps = 0;
      for (final _ in buildElkLayoutPartsSteps(module, result)) {
        steps++;
      }
      // Each loop over the 2,600 cells or wires, at kWorkStepItems (512) a
      // step: at least six loops' worth of steps beyond the enumeration.
      expect(steps - enumerationSteps, greaterThan(2600 * 6 ~/ kWorkStepItems));
    });

    test(
      'run to the end it leaves the whole build\'s input, byte for byte',
      () {
        final module = _chain(2600);
        final result = WorkStepResult<ElkLayoutParts>();
        final iterator = buildElkLayoutPartsSteps(module, result).iterator;
        var pauses = 0;
        while (iterator.moveNext()) {
          pauses++;
        }
        expect(pauses, greaterThan(0));
        final whole = buildElkLayoutParts(_chain(2600));
        expect(_text(result.value), _text(whole));
        expect(result.value.banks, isEmpty);
        expect(result.value.fanouts, isEmpty);
      },
    );

    test('a cone is the same by steps and whole', () {
      final module = _chain(2600);
      final only = _cone(100, 140);
      final result = WorkStepResult<ElkLayoutParts>();
      drainWorkSteps(buildElkLayoutPartsSteps(module, result, only: only));
      final whole = buildElkLayoutParts(_chain(2600), only: only);
      expect(_text(result.value), _text(whole));
      expect(
        (result.value.input['children']! as List<Object?>).length,
        41,
        reason: 'the 41 cells of the cone and no boundary port',
      );
      expect((result.value.input['edges']! as List<Object?>).length, 40);
    });
  });

  group('the scope\'s net-edge enumeration', () {
    test('is made once however many cone inputs the scope builds', () {
      final module = _chain(2600);
      for (var cone = 0; cone < 5; cone++) {
        buildElkLayoutParts(module, only: _cone(cone * 10, cone * 10 + 5));
      }
      expect(wholeModuleNetEdgeWalks, 1);
    });

    test('is the one the schematic graph was built from', () {
      final model = _model(2600);
      final scope = const SchematicGraphBuilder().scope(
        model,
        model.modules['chain']!,
      );
      expect(wholeModuleNetEdgeWalks, 1);
      buildElkLayoutParts(scope.module);
      buildElkLayoutParts(scope.module, only: _cone(0, 5));
      expect(wholeModuleNetEdgeWalks, 1);
    });

    test('is made per module: another module has its own', () {
      final a = _chain(30);
      final b = _chain(30);
      buildElkLayoutParts(a);
      buildElkLayoutParts(b);
      expect(wholeModuleNetEdgeWalks, 2);
      buildElkLayoutParts(a);
      expect(wholeModuleNetEdgeWalks, 2);
    });

    test('a cone input is what a fresh walk of the scope gives', () {
      final remembered = _chain(2600);
      buildElkLayoutParts(remembered);
      final fresh = _chain(2600);
      final only = _cone(2000, 2040);
      expect(
        _text(buildElkLayoutParts(remembered, only: only)),
        _text(buildElkLayoutParts(fresh, only: only)),
      );
      expect(wholeModuleNetEdgeWalks, 2);
    });
  });
}
