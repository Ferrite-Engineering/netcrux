// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The crossing cone walk (netcrux#104), checked against cones derived by hand
// from the two-level fixture `test/fixtures/cone/cone_two_level.json`:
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
//
// Wire ids are the ones `enumerateNetEdges` gives (`e_<net>_<k>`, nets
// numbered per module, so the same id names different wires in different
// modules). The rules the derivations apply: a level is one step through a
// leaf cell; a submodule pin continues at the child's port, and a port of a
// scope other than the top at the parent's instance pin, in the same level.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/cone_membership.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';

NetlistModel _load(String path) => NetlistModel.fromJson(
  jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>,
);

const _top = HierarchyNode(path: <String>[], moduleName: 'top');
const _mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');
const _leaf = HierarchyNode(
  path: <String>['u_mid', 'u_leaf'],
  moduleName: 'leaf',
);

ConeScopeGraphs _graphs(NetlistModel model, HierarchyNode scope) {
  const builder = SchematicGraphBuilder();
  return ConeScopeGraphs(
    model: model,
    scope: scope,
    scopeGraph: builder.build(model, scope),
    build: (node) => builder.build(model, node),
  );
}

ConeScopeMembers _m({
  Set<String> cells = const <String>{},
  Set<String> edges = const <String>{},
  Set<String> ports = const <String>{},
  Set<String> frames = const <String>{},
}) => ConeScopeMembers(
  cells: cells,
  edges: edges,
  boundaryPorts: ports,
  frames: frames,
);

void main() {
  late NetlistModel model;
  setUpAll(() => model = _load('test/fixtures/cone/cone_two_level.json'));

  CrossingCone walk(
    HierarchyNode scope,
    SelectedElement root, {
    required int? depth,
    ConeOfInfluenceMode mode = ConeOfInfluenceMode.fanin,
  }) => crossingConeMembership(
    _graphs(model, scope),
    root,
    mode: mode,
    depth: depth,
  );

  group('fan-in of top.g_out: into u_mid, into u_leaf, back out to top', () {
    const root = SelectedElement.cell(cellId: 'g_out');

    test('depth 1 reaches u_leaf.g_leaf two boundaries down', () {
      // g_out:A <- e_8_0 <- u_mid:y, a submodule pin: continue at mid's
      // port:y in the same level. port:y <- e_5_0 <- u_leaf:o: continue at
      // leaf's port:o. port:o <- e_3_0 <- g_leaf:Y, a leaf cell: the one
      // level is spent here.
      final cone = walk(_top, root, depth: 1);
      expect(cone.scopes.keys, <HierarchyNode>[_top, _mid, _leaf]);
      expect(
        cone.membersOf(_top),
        _m(cells: {'g_out'}, edges: {'e_8_0'}, frames: {'u_mid'}),
      );
      expect(
        cone.membersOf(_mid),
        _m(edges: {'e_5_0'}, ports: {'port:y'}, frames: {'u_leaf'}),
      );
      expect(
        cone.membersOf(_leaf),
        _m(cells: {'g_leaf'}, edges: {'e_3_0'}, ports: {'port:o'}),
      );
      expect(cone.crossesScopes, isTrue);
      expect(cone.outermost, _top);
    });

    test('depth 2 climbs out of u_leaf to g_and in u_mid', () {
      // g_leaf:A <- e_2_0 <- port:i of leaf: up to mid's u_leaf:i in the
      // same level. u_leaf:i <- e_6_0 <- g_and:Y, a leaf cell.
      final cone = walk(_top, root, depth: 2);
      expect(
        cone.membersOf(_mid),
        _m(
          cells: {'g_and'},
          edges: {'e_5_0', 'e_6_0'},
          ports: {'port:y'},
          frames: {'u_leaf'},
        ),
      );
      expect(
        cone.membersOf(_leaf),
        _m(
          cells: {'g_leaf'},
          edges: {'e_3_0', 'e_2_0'},
          ports: {'port:o', 'port:i'},
        ),
      );
    });

    test('depth 3 climbs out of u_mid to g_in and port:x1 in top', () {
      // g_and:A <- e_2_0 <- port:a: up to top's u_mid:a. u_mid:a <- e_7_0
      // <- g_in:Y, a leaf cell. g_and:B <- e_3_0 <- port:b: up to top's
      // u_mid:b <- e_3_0 <- port:x1, top's own port: the walk ends there.
      // x2 is never reached: p feeds q, not y.
      final cone = walk(_top, root, depth: 3);
      expect(
        cone.membersOf(_top),
        _m(
          cells: {'g_out', 'g_in'},
          edges: {'e_8_0', 'e_7_0', 'e_3_0'},
          ports: {'port:x1'},
          frames: {'u_mid'},
        ),
      );
      expect(
        cone.membersOf(_mid),
        _m(
          cells: {'g_and'},
          edges: {'e_5_0', 'e_6_0', 'e_2_0', 'e_3_0'},
          ports: {'port:y', 'port:a', 'port:b'},
          frames: {'u_leaf'},
        ),
      );
    });

    test('depth 4 adds port:x0 behind g_in', () {
      final cone = walk(_top, root, depth: 4);
      expect(
        cone.membersOf(_top),
        _m(
          cells: {'g_out', 'g_in'},
          edges: {'e_8_0', 'e_7_0', 'e_3_0', 'e_2_0'},
          ports: {'port:x1', 'port:x0'},
          frames: {'u_mid'},
        ),
      );
      // Deeper walks find nothing more.
      expect(walk(_top, root, depth: 8), cone);
    });

    test('Stay in this scope steps through u_mid as one cell instead', () {
      // The walk in one scope: g_out:A <- u_mid:y, and u_mid is a cell whose
      // other pins (a, b, p, q) are the next level. At depth 2 that reaches
      // x2, which does not drive y: the answer crossing corrects.
      final graph = const SchematicGraphBuilder().build(model, _top);
      final flat = coneMembership(
        graph,
        root,
        mode: ConeOfInfluenceMode.fanin,
        depth: 2,
      );
      expect(flat.highlightedCellIds, {'g_out', 'u_mid', 'g_in'});
      expect(flat.highlightedBoundaryPortIds, {'port:x1', 'port:x2'});
      expect(
        walk(
          _top,
          root,
          depth: 2,
        ).membersOf(_top).boundaryPorts.contains('port:x2'),
        isFalse,
      );
    });
  });

  group('fan-out of g_and from scope top.u_mid: down, then up to top', () {
    const root = SelectedElement.cell(cellId: 'g_and');

    test('depth 1 goes down into u_leaf', () {
      // g_and:Y -> e_6_0 -> u_leaf:i: down to leaf's port:i, in the same
      // level. port:i -> e_2_0 -> g_leaf:A, a leaf cell.
      final cone = walk(
        _mid,
        root,
        mode: ConeOfInfluenceMode.fanout,
        depth: 1,
      );
      expect(cone.scopes.keys, <HierarchyNode>[_mid, _leaf]);
      expect(
        cone.membersOf(_mid),
        _m(cells: {'g_and'}, edges: {'e_6_0'}, frames: {'u_leaf'}),
      );
      expect(
        cone.membersOf(_leaf),
        _m(cells: {'g_leaf'}, edges: {'e_2_0'}, ports: {'port:i'}),
      );
      expect(cone.outermost, _mid);
    });

    test('depth 2 climbs out of u_mid into top, to g_out', () {
      // g_leaf:Y -> e_3_0 -> port:o: up to mid's u_leaf:o -> e_5_0 ->
      // port:y, the cone's own scope's port: up to top's u_mid:y -> e_8_0
      // -> g_out:A, a leaf cell.
      final cone = walk(
        _mid,
        root,
        mode: ConeOfInfluenceMode.fanout,
        depth: 2,
      );
      expect(cone.scopes.keys, <HierarchyNode>[_mid, _leaf, _top]);
      expect(
        cone.membersOf(_top),
        _m(cells: {'g_out'}, edges: {'e_8_0'}, frames: {'u_mid'}),
      );
      expect(
        cone.membersOf(_mid),
        _m(
          cells: {'g_and'},
          edges: {'e_6_0', 'e_5_0'},
          ports: {'port:y'},
          frames: {'u_leaf'},
        ),
      );
      expect(
        cone.membersOf(_leaf),
        _m(
          cells: {'g_leaf'},
          edges: {'e_2_0', 'e_3_0'},
          ports: {'port:i', 'port:o'},
        ),
      );
      expect(cone.outermost, _top);
    });

    test('depth 3 reaches top port:z', () {
      final cone = walk(
        _mid,
        root,
        mode: ConeOfInfluenceMode.fanout,
        depth: 3,
      );
      expect(
        cone.membersOf(_top),
        _m(
          cells: {'g_out'},
          edges: {'e_8_0', 'e_5_0'},
          ports: {'port:z'},
          frames: {'u_mid'},
        ),
      );
    });
  });

  group('depth counting across boundaries', () {
    test('a boundary costs no level, a leaf cell costs one', () {
      // The leaf cells of the fan-in cone of g_out, by depth, are g_leaf
      // (1), g_and (2), g_in (3): one per level, however many ports lie
      // between them (two, one, one).
      List<String> leafCellsAt(int depth) {
        final cone = walk(
          _top,
          const SelectedElement.cell(cellId: 'g_out'),
          depth: depth,
        );
        return <String>[
          for (final members in cone.scopes.values) ...members.cells,
        ]..sort();
      }

      expect(leafCellsAt(0), <String>['g_out']);
      expect(leafCellsAt(1), <String>['g_leaf', 'g_out']);
      expect(leafCellsAt(2), <String>['g_and', 'g_leaf', 'g_out']);
      expect(leafCellsAt(3), <String>['g_and', 'g_in', 'g_leaf', 'g_out']);
    });

    test('no limit walks until nothing new is reached', () {
      // The fan-in of g_out stops growing at depth 4 (port:x0 behind g_in
      // is the last thing reached), so the walk with no limit is the
      // depth-4 cone; the fan-out of mid.g_and stops at depth 3 (top's
      // port:z). Both cross two module boundaries.
      expect(
        walk(_top, const SelectedElement.cell(cellId: 'g_out'), depth: null),
        walk(_top, const SelectedElement.cell(cellId: 'g_out'), depth: 4),
      );
      final up = walk(
        _mid,
        const SelectedElement.cell(cellId: 'g_and'),
        mode: ConeOfInfluenceMode.fanout,
        depth: null,
      );
      expect(
        up,
        walk(
          _mid,
          const SelectedElement.cell(cellId: 'g_and'),
          mode: ConeOfInfluenceMode.fanout,
          depth: 3,
        ),
      );
      expect(up.scopes.keys, <HierarchyNode>[_mid, _leaf, _top]);
    });

    test('depth 0 is the root alone', () {
      final cone = walk(
        _top,
        const SelectedElement.cell(cellId: 'g_out'),
        depth: 0,
      );
      expect(cone.scopes.keys, <HierarchyNode>[_top]);
      expect(cone.membersOf(_top), _m(cells: {'g_out'}));
    });
  });

  group('a module the net only passes through', () {
    test('fan-in of port:w is an empty u_mid frame with pins q and p', () {
      // port:w <- e_6_0 <- u_mid:q: down to mid's port:q <- e_4_0 <- port:p:
      // up to top's u_mid:p <- e_4_0 <- port:x2, top's own port. All in one
      // level, through no cell.
      final cone = walk(
        _top,
        const SelectedElement.boundaryPort(portId: 'port:w', portName: 'w'),
        depth: 1,
      );
      expect(cone.scopes.keys, <HierarchyNode>[_top, _mid]);
      expect(
        cone.membersOf(_top),
        _m(
          edges: {'e_6_0', 'e_4_0'},
          ports: {'port:w', 'port:x2'},
          frames: {'u_mid'},
        ),
      );
      expect(
        cone.membersOf(_mid),
        _m(edges: {'e_4_0'}, ports: {'port:q', 'port:p'}),
      );
    });
  });

  group('seeds on a boundary', () {
    test('a submodule instance root is a frame whose pins lead inside', () {
      // Seeds u_mid:a, b, p, y, q, each also continued at mid's port. In
      // top: u_mid:a <- g_in, u_mid:b <- x1, u_mid:p <- x2. In mid:
      // port:y <- u_leaf:o (down to leaf's port:o <- g_leaf), port:q <-
      // port:p, already visited.
      final cone = walk(
        _top,
        const SelectedElement.cell(cellId: 'u_mid'),
        depth: 1,
      );
      expect(
        cone.membersOf(_top),
        _m(
          cells: {'g_in'},
          edges: {'e_7_0', 'e_3_0', 'e_4_0'},
          ports: {'port:x1', 'port:x2'},
          frames: {'u_mid'},
        ),
      );
      expect(
        cone.membersOf(_mid),
        _m(
          edges: {'e_5_0', 'e_4_0'},
          ports: {'port:a', 'port:b', 'port:p', 'port:y', 'port:q'},
          frames: {'u_leaf'},
        ),
      );
      expect(
        cone.membersOf(_leaf),
        _m(cells: {'g_leaf'}, edges: {'e_3_0'}, ports: {'port:o'}),
      );
    });

    test("a port of the cone's own scope continues in the parent", () {
      // Fan-in of leaf's port:i from scope u_mid.u_leaf: nothing inside
      // drives port:i (it is an input), but in mid u_leaf:i <- e_6_0 <-
      // g_and:Y.
      final cone = walk(
        _leaf,
        const SelectedElement.boundaryPort(portId: 'port:i', portName: 'i'),
        depth: 1,
      );
      expect(cone.outermost, _mid);
      expect(
        cone.membersOf(_mid),
        _m(cells: {'g_and'}, edges: {'e_6_0'}, frames: {'u_leaf'}),
      );
      expect(cone.membersOf(_leaf), _m(ports: {'port:i'}));
    });
  });

  group('a cone that does not cross is the walk in one scope', () {
    // large_chain is one flat top module of 32 inverters: nothing to enter,
    // no parent to climb into, so the crossing walk must give exactly the
    // cone coneViewMembership gives, for every root, direction and depth.
    test('every inverter, both directions, depths 1 to 8', () {
      final chain = _load('test/fixtures/verilog/large_chain.expected.json');
      final scope = HierarchyNode.rootOf(chain)!;
      final graph = const SchematicGraphBuilder().build(chain, scope);
      final graphs = _graphs(chain, scope);
      for (final cell in graph.cells) {
        for (final direction in ConeViewDirection.values) {
          for (final depth in kConeViewDepths) {
            final root = SelectedElement.cell(cellId: cell.id);
            final crossing = crossingConeViewMembership(
              graphs,
              root,
              direction: direction,
              depth: depth,
            );
            final flat = coneViewMembership(
              graph,
              root,
              direction: direction,
              depth: depth,
            );
            expect(crossing.crossesScopes, isFalse);
            final own = crossing.membersOf(scope);
            expect(own.cells, flat.highlightedCellIds);
            expect(own.edges, flat.highlightedEdgeIds);
            expect(own.boundaryPorts, flat.highlightedBoundaryPortIds);
          }
        }
      }
    });
  });

  test('fan-in and fan-out together is the union of the two cones', () {
    final graphs = _graphs(model, _mid);
    const root = SelectedElement.cell(cellId: 'g_and');
    final both = crossingConeViewMembership(
      graphs,
      root,
      direction: ConeViewDirection.fanInAndFanOut,
      depth: 2,
    );
    final fanIn = crossingConeMembership(
      graphs,
      root,
      mode: ConeOfInfluenceMode.fanin,
      depth: 2,
    );
    final fanOut = crossingConeMembership(
      graphs,
      root,
      mode: ConeOfInfluenceMode.fanout,
      depth: 2,
    );
    expect(both, unionCrossingCones(fanIn, fanOut));
    // Fan-in climbs to top through port:a and port:b (g_in, x1); fan-out
    // through port:y (g_out).
    expect(both.membersOf(_top).cells, {'g_in', 'g_out'});
  });
}
