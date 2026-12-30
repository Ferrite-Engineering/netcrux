// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The pins a crossing cone passes between its own scope and another module
// through (what a Cone of Influence trace on the whole scope marks), and the
// per-pin wire index the walk uses, on the two-level fixture
// `test/fixtures/cone/cone_two_level.json`. The cones are the ones
// `test/services/schematic/cone_crossing_test.dart` derives by hand:
//
//   top                                     mid (instance u_mid)
//     x0 --e_2_0--> g_in:A                    a --e_2_0--> g_and:A
//     g_in:Y --e_7_0--> u_mid:a               b --e_3_0--> g_and:B
//     x1 --e_3_0--> u_mid:b                   g_and:Y --e_6_0--> u_leaf:i
//     x2 --e_4_0--> u_mid:p                   u_leaf:o --e_5_0--> y
//     u_mid:y --e_8_0--> g_out:A              p --e_4_0--> q   (feed-through)
//     u_mid:q --e_6_0--> w
//     g_out:Y --e_5_0--> z                  leaf (instance u_mid.u_leaf)
//                                             i --e_2_0--> g_leaf:A
//                                             g_leaf:Y --e_3_0--> o

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';

const _top = HierarchyNode(path: <String>[], moduleName: 'top');
const _mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');

void main() {
  late NetlistModel model;
  setUpAll(
    () => model = NetlistModel.fromJson(
      jsonDecode(
            File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
          )
          as Map<String, Object?>,
    ),
  );

  ConeScopeGraphs graphsOf(HierarchyNode scope) {
    const builder = SchematicGraphBuilder();
    return ConeScopeGraphs(
      model: model,
      scope: scope,
      scopeGraph: builder.build(model, scope),
      build: (node) => builder.build(model, node),
    );
  }

  group('leavingPinsOf', () {
    test('fan-in of top.g_out: into u_mid at y, back out at a and b', () {
      // The whole cone enters u_mid through its output y (u_mid:y drives
      // g_out:A) and comes back into top through its inputs a and b. top is
      // the top module: its own ports lead nowhere, so none is marked.
      final graphs = graphsOf(_top);
      final cone = crossingConeMembership(
        graphs,
        const SelectedElement.cell(cellId: 'g_out'),
        mode: ConeOfInfluenceMode.fanin,
        depth: null,
      );
      expect(cone.leavingPinsOf(graphs), <String>{
        'u_mid:y',
        'u_mid:a',
        'u_mid:b',
      });
    });

    test("fan-in of mid.g_and: up into top through mid's ports a and b", () {
      final graphs = graphsOf(_mid);
      final cone = crossingConeMembership(
        graphs,
        const SelectedElement.cell(cellId: 'g_and'),
        mode: ConeOfInfluenceMode.fanin,
        depth: null,
      );
      expect(cone.leavingPinsOf(graphs), <String>{'port:a', 'port:b'});
    });

    test('fan-out of mid.g_and: through u_leaf (i in, o out) and up at y', () {
      final graphs = graphsOf(_mid);
      final cone = crossingConeMembership(
        graphs,
        const SelectedElement.cell(cellId: 'g_and'),
        mode: ConeOfInfluenceMode.fanout,
        depth: null,
      );
      expect(cone.leavingPinsOf(graphs), <String>{
        'u_leaf:i',
        'u_leaf:o',
        'port:y',
      });
    });

    test('a cone that never leaves its scope marks nothing', () {
      // Fan-in of g_in at one level: g_in:A <- port:x0, top's own port.
      final graphs = graphsOf(_top);
      final cone = crossingConeMembership(
        graphs,
        const SelectedElement.cell(cellId: 'g_in'),
        mode: ConeOfInfluenceMode.fanin,
        depth: 1,
      );
      expect(cone.crossesScopes, isFalse);
      expect(cone.leavingPinsOf(graphs), isEmpty);
    });
  });

  group('canLeaveScope', () {
    test('top holds the instance u_mid; mid and leaf have a parent', () {
      expect(graphsOf(_top).canLeaveScope, isTrue);
      expect(graphsOf(_mid).canLeaveScope, isTrue);
      expect(
        graphsOf(
          const HierarchyNode(
            path: <String>['u_mid', 'u_leaf'],
            moduleName: 'leaf',
          ),
        ).canLeaveScope,
        isTrue,
      );
    });

    test('a flat top module cannot be left, and builds nothing to say so', () {
      // The fixture's leaf module alone, as the top: one $not cell, no
      // submodule instance, no parent.
      final json =
          jsonDecode(
                File(
                  'test/fixtures/cone/cone_two_level.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      final leaf = Map<String, Object?>.of(
        (json['modules']! as Map<String, Object?>)['leaf']!
            as Map<String, Object?>,
      )..['attributes'] = <String, Object?>{'top': '1'};
      final flat = NetlistModel.fromJson(<String, Object?>{
        'modules': <String, Object?>{'leaf': leaf},
      });
      const scope = HierarchyNode(path: <String>[], moduleName: 'leaf');
      var built = 0;
      final graphs = ConeScopeGraphs(
        model: flat,
        scope: scope,
        scopeGraph: const SchematicGraphBuilder().build(flat, scope),
        build: (node) {
          built++;
          return const SchematicGraphBuilder().build(flat, node);
        },
      );
      expect(graphs.canLeaveScope, isFalse);
      expect(built, 0);
    });
  });

  group('edgesAt', () {
    test("indexes each pin's wires by sink or driver, in graph order", () {
      final graphs = graphsOf(_top);
      final edges = graphs.graphOf(_top).edges;
      final bySink = graphs.edgesAt(_top, sink: true);
      final byDriver = graphs.edgesAt(_top, sink: false);
      for (var i = 0; i < edges.length; i++) {
        expect(bySink[edges[i].targetPortId], contains(i));
        expect(byDriver[edges[i].sourcePortId], contains(i));
      }
      for (final list in <List<int>>[...bySink.values, ...byDriver.values]) {
        expect(list, List<int>.of(list)..sort());
      }
      expect(
        <int>[for (final list in bySink.values) ...list]..sort(),
        List<int>.generate(edges.length, (i) => i),
      );
      // u_mid:a is driven by g_in:Y over top's e_7_0.
      expect(
        <String>[
          for (final i in bySink['u_mid:a']!) edges[i].id,
        ],
        <String>['e_7_0'],
      );
      expect(identical(graphs.edgesAt(_top, sink: true), bySink), isTrue);
    });
  });
}
