// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The drawing of a cone that crossed module boundaries (netcrux#104): drawn
// ids, frames, frame pins, origins and the layout input, for cones of the
// two-level fixture whose walks `cone_crossing_test.dart` derives by hand.
// The drawn ids follow `docs/ARCHITECTURE.md` §6.6: the cone's own scope keeps its
// ids; a cell of scope X is `<X's canonical path>.<cell>`; a wire of X is
// `@<X's canonical path>/<wire>`; a frame is its instance's drawn id.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/services/layout/elk_cone_input.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/cone_drawing.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';

const _top = HierarchyNode(path: <String>[], moduleName: 'top');
const _mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');
const _leaf = HierarchyNode(
  path: <String>['u_mid', 'u_leaf'],
  moduleName: 'leaf',
);

/// leaf's two wires, drawn inside the u_mid.u_leaf frame of a cone of top.
const _leafIn =
    '@top.u_mid.u_leaf/e_2_0 top.u_mid.u_leaf:i top.u_mid.u_leaf.g_leaf:A';
const _leafOut =
    '@top.u_mid.u_leaf/e_3_0 top.u_mid.u_leaf.g_leaf:Y top.u_mid.u_leaf:o';

Map<String, Object?> _fixtureJson() =>
    jsonDecode(
          File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
        )
        as Map<String, Object?>;

/// A submodule instance of [type] with input p and output q on those nets.
Map<String, Object?> _instance(String type, {required int p, required int q}) =>
    <String, Object?>{
      'type': type,
      'parameters': <String, Object?>{},
      'attributes': <String, Object?>{},
      'port_directions': <String, Object?>{'p': 'input', 'q': 'output'},
      'connections': <String, Object?>{
        'p': <int>[p],
        'q': <int>[q],
      },
    };

ConeScopeGraphs _graphs(NetlistModel model, HierarchyNode scope) {
  const builder = SchematicGraphBuilder();
  return ConeScopeGraphs(
    model: model,
    scope: scope,
    scopeGraph: builder.build(model, scope),
    build: (node) => builder.build(model, node),
  );
}

ConeDrawing? _draw(
  NetlistModel model,
  HierarchyNode scope,
  SelectedElement root, {
  required int depth,
  ConeOfInfluenceMode mode = ConeOfInfluenceMode.fanin,
}) {
  final graphs = _graphs(model, scope);
  final cone = crossingConeMembership(graphs, root, mode: mode, depth: depth);
  return coneDrawing(
    cone,
    graphs,
    moduleOf: (node) {
      final module = node.resolve(model);
      return module == null ? null : schematicScopeModule(model, module);
    },
  );
}

void main() {
  late NetlistModel model;
  setUpAll(() => model = NetlistModel.fromJson(_fixtureJson()));

  group('fan-in of top.g_out at depth 3', () {
    late ConeDrawing drawing;
    setUp(() {
      drawing = _draw(
        model,
        _top,
        const SelectedElement.cell(cellId: 'g_out'),
        depth: 3,
      )!;
    });

    test('cells: own ids in top, canonical paths elsewhere', () {
      expect(drawing.graph.cells.map((c) => c.id), <String>[
        'g_in',
        'g_out',
        'top.u_mid.g_and',
        'top.u_mid.u_leaf.g_leaf',
      ]);
      // A cell of another scope is labelled with its own name; its pins
      // follow its drawn id.
      final gAnd = drawing.graph.cells[2];
      expect(gAnd.displayLabel, 'g_and');
      expect(gAnd.ports.map((p) => p.id), <String>[
        'top.u_mid.g_and:A',
        'top.u_mid.g_and:B',
        'top.u_mid.g_and:Y',
      ]);
      // u_mid and u_leaf are frames, never cells.
      expect(drawing.graph.cells.map((c) => c.id), isNot(contains('u_mid')));
      expect(drawing.graph.boundaryPorts.map((p) => p.id), <String>[
        'port:x1',
      ]);
    });

    test('wires: both ends drawn, crossing frame edges at frame pins', () {
      // top: e_7_0 g_in:Y -> u_mid:a, e_3_0 x1 -> u_mid:b, e_8_0 u_mid:y ->
      // g_out:A (x0, x2, w, z are not in the cone, so their wires are not
      // drawn). mid: a -> g_and:A, b -> g_and:B, g_and:Y -> u_leaf:i,
      // u_leaf:o -> y (p -> q is not: neither end is in the cone). leaf:
      // i -> g_leaf:A, g_leaf:Y -> o.
      expect(
        <String>[
          for (final e in drawing.graph.edges)
            '${e.id} ${e.sourcePortId} ${e.targetPortId}',
        ],
        <String>[
          'e_7_0 g_in:Y u_mid:a',
          'e_3_0 port:x1 u_mid:b',
          'e_8_0 u_mid:y g_out:A',
          '@top.u_mid/e_2_0 u_mid:a top.u_mid.g_and:A',
          '@top.u_mid/e_3_0 u_mid:b top.u_mid.g_and:B',
          '@top.u_mid/e_6_0 top.u_mid.g_and:Y top.u_mid.u_leaf:i',
          '@top.u_mid/e_5_0 top.u_mid.u_leaf:o u_mid:y',
          _leafIn,
          _leafOut,
        ],
      );
      // Own wires keep their net ids; every other scope's net gets its own
      // negative id, so mid's net 5 never lights top's net 5.
      final nets = <String, int>{
        for (final e in drawing.graph.edges) e.id: e.netId,
      };
      expect(nets['e_8_0'], 8);
      expect(nets['@top.u_mid/e_5_0'], isNegative);
      expect(
        nets.values.where((n) => n < 0).toSet(),
        hasLength(6),
        reason: 'six foreign nets, six distinct ids',
      );
    });

    test('frames: outer first, with the pins the cone uses', () {
      expect(drawing.frames, hasLength(2));
      final mid = drawing.frames[0];
      expect(mid.id, 'u_mid');
      expect(mid.title, 'u_mid (mid)');
      expect(mid.scope, _mid);
      expect(mid.parentId, isNull);
      // In mid's port order (a, b, p, y, q): p and q are not used.
      expect(
        <String>[
          for (final p in mid.pins) '${p.id} ${p.side.name}',
        ],
        <String>['u_mid:a west', 'u_mid:b west', 'u_mid:y east'],
      );
      final leaf = drawing.frames[1];
      expect(leaf.id, 'top.u_mid.u_leaf');
      expect(leaf.parentId, 'u_mid');
      expect(leaf.pins.map((p) => p.name), <String>['i', 'o']);
    });

    test('origins name the real scope and id', () {
      expect(
        drawing.origins['top.u_mid.g_and'],
        const ElementOrigin(scope: _mid, localId: 'g_and'),
      );
      expect(
        drawing.origins['top.u_mid.u_leaf'],
        const ElementOrigin(scope: _mid, localId: 'u_leaf'),
      );
      expect(
        drawing.origins['@top.u_mid.u_leaf/e_3_0'],
        const ElementOrigin(scope: _leaf, localId: 'e_3_0', localNetId: 3),
      );
      // The cone's own scope needs none, its frame u_mid included.
      expect(drawing.origins.containsKey('g_out'), isFalse);
      expect(drawing.origins.containsKey('u_mid'), isFalse);
    });

    test('the layout input nests the frames, with only the used pins', () {
      final input = buildElkConeLayoutInput(drawing.scopes);
      expect(
        (input['layoutOptions']! as Map)['elk.hierarchyHandling'],
        'INCLUDE_CHILDREN',
      );
      final root = (input['children']! as List).cast<Map<String, Object?>>();
      expect(root.map((n) => n['id']), <String>[
        'port:x1',
        'g_in',
        'u_mid',
        'g_out',
      ]);
      final mid = root[2];
      expect(
        (mid['ports']! as List).cast<Map<String, Object?>>().map(
          (p) => p['id'],
        ),
        <String>['u_mid:a', 'u_mid:b', 'u_mid:y'],
      );
      expect(
        (mid['labels']! as List).single,
        containsPair('text', 'u_mid (mid)'),
      );
      final inMid = (mid['children']! as List).cast<Map<String, Object?>>();
      expect(inMid.map((n) => n['id']), <String>[
        'top.u_mid.g_and',
        'top.u_mid.u_leaf',
      ]);
      final leaf = inMid[1];
      expect(
        (leaf['children']! as List).cast<Map<String, Object?>>().single['id'],
        'top.u_mid.u_leaf.g_leaf',
      );
      expect(
        (leaf['edges']! as List).cast<Map<String, Object?>>().map(
          (e) =>
              '${e['id']} ${(e['sources']! as List).single} '
              '${(e['targets']! as List).single}',
        ),
        <String>[
          _leafIn,
          _leafOut,
        ],
      );
      // The same cone gives the same bytes.
      expect(
        jsonEncode(buildElkConeLayoutInput(drawing.scopes)),
        jsonEncode(input),
      );
    });
  });

  group('a module the net only passes through', () {
    test('is an empty frame its wire crosses through a point', () {
      final drawing = _draw(
        model,
        _top,
        const SelectedElement.boundaryPort(portId: 'port:w', portName: 'w'),
        depth: 1,
      )!;
      expect(drawing.graph.cells, isEmpty);
      expect(
        drawing.frames.single.pins.map((p) => '${p.name} ${p.direction}'),
        <String>['p ${PortDirection.input}', 'q ${PortDirection.output}'],
      );
      expect(
        <String>[
          for (final e in drawing.graph.edges)
            '${e.id} ${e.sourcePortId} ${e.targetPortId}',
        ],
        <String>[
          'e_4_0 port:x2 u_mid:p',
          'e_6_0 u_mid:q port:w',
          '@top.u_mid/e_4_0 u_mid:p u_mid:q',
        ],
      );
      final input = buildElkConeLayoutInput(drawing.scopes);
      final frame = (input['children']! as List)
          .cast<Map<String, Object?>>()
          .singleWhere((n) => n['id'] == 'u_mid');
      expect(
        (frame['children']! as List).cast<Map<String, Object?>>().single,
        <String, Object?>{
          'id': '@top.u_mid/e_4_0#via',
          'width': 2,
          'height': 2,
        },
      );
      expect(
        (frame['edges']! as List).cast<Map<String, Object?>>().map(
          (e) =>
              '${e['id']} ${(e['sources']! as List).single} '
              '${(e['targets']! as List).single}',
        ),
        <String>[
          '@top.u_mid/e_4_0#in u_mid:p @top.u_mid/e_4_0#via',
          '@top.u_mid/e_4_0#out @top.u_mid/e_4_0#via u_mid:q',
        ],
      );
    });

    test('the parser joins the two halves and drops the point', () {
      // A result shaped as the engine writes it: the frame at (100, 10),
      // the halves inside it in frame coordinates.
      const result = '''
{"id":"root","x":0,"y":0,"width":300,"height":100,
 "children":[
  {"id":"u_mid","x":100,"y":10,"width":80,"height":50,
   "ports":[{"id":"u_mid:p","x":-4,"y":20,"width":4,"height":4},
            {"id":"u_mid:q","x":80,"y":20,"width":4,"height":4}],
   "children":[{"id":"@top.u_mid/e_4_0#via","x":40,"y":21,"width":2,"height":2}],
   "edges":[
    {"id":"@top.u_mid/e_4_0#in","sections":[{"startPoint":{"x":-4,"y":22},"endPoint":{"x":40,"y":22}}]},
    {"id":"@top.u_mid/e_4_0#out","sections":[{"startPoint":{"x":42,"y":22},"endPoint":{"x":84,"y":22}}]}]}],
 "edges":[{"id":"e_6_0","sections":[{"startPoint":{"x":184,"y":32},"endPoint":{"x":250,"y":32}}]}]}
''';
      final layout = parseElkConeLayout(result);
      expect(layout.nodes.map((n) => n.id), <String>['u_mid']);
      expect(layout.findNode('u_mid')!.ports['u_mid:q']!.x, 80);
      final through = layout.findEdge('@top.u_mid/e_4_0')!;
      expect(
        through.points.map((p) => '${p.x},${p.y}'),
        <String>['96.0,32.0', '140.0,32.0', '142.0,32.0', '184.0,32.0'],
      );
      expect(layout.findEdge('e_6_0')!.points.first.x, 184);
    });
  });

  group('when the cone cannot be drawn across scopes', () {
    test('a cell of the own scope named like a drawn id gives none', () {
      // top gains a cell literally named `top.u_mid.g_and`, the drawn id of
      // mid's g_and: the drawing would name two cells one way, so there is
      // none and the canvas draws the cone in one scope.
      final json = _fixtureJson();
      final modules = json['modules']! as Map<String, Object?>;
      final top = modules['top']! as Map<String, Object?>;
      (top['cells']!
          as Map<String, Object?>)['top.u_mid.g_and'] = <String, Object?>{
        'hide_name': 0,
        'type': r'$not',
        'parameters': <String, Object?>{},
        'attributes': <String, Object?>{},
        'port_directions': <String, Object?>{'A': 'input', 'Y': 'output'},
        'connections': <String, Object?>{
          'A': <int>[2],
          'Y': <int>[9],
        },
      };
      final clashing = NetlistModel.fromJson(json);
      expect(
        _draw(
          clashing,
          _top,
          const SelectedElement.cell(cellId: 'g_out'),
          depth: 3,
        ),
        isNull,
      );
      // Without the clash the same cone draws.
      expect(
        _draw(
          model,
          _top,
          const SelectedElement.cell(cellId: 'g_out'),
          depth: 3,
        ),
        isNotNull,
      );
    });

    test('two scopes with one canonical path give none', () {
      // Instance names can hold a dot (generate blocks), so top's instance
      // `g.u` and the instance `u` inside top's `g` are both `top.g.u`.
      // Both are of `thru`, whose one wire p -> q has no cell: no drawn cell
      // clashes, only the wire, which both scopes would draw as
      // `@top.g.u/e_2_0` with two origins. Fan-in of g_and at depth 1 walks
      // through both (a boundary costs no level): A <- g.u:q, inside g.u
      // q <- p, out to x0; B <- g:q, inside g u:q, inside g.u q <- p, out
      // to g's p, out to x1.
      Map<String, Object?> netlist(String instance) => <String, Object?>{
        'modules': <String, Object?>{
          'thru': <String, Object?>{
            'ports': <String, Object?>{
              'p': <String, Object?>{
                'direction': 'input',
                'bits': <int>[2],
              },
              'q': <String, Object?>{
                'direction': 'output',
                'bits': <int>[2],
              },
            },
            'cells': <String, Object?>{},
            'netnames': <String, Object?>{},
          },
          'gm': <String, Object?>{
            'ports': <String, Object?>{
              'p': <String, Object?>{
                'direction': 'input',
                'bits': <int>[2],
              },
              'q': <String, Object?>{
                'direction': 'output',
                'bits': <int>[3],
              },
            },
            'cells': <String, Object?>{
              'u': _instance('thru', p: 2, q: 3),
            },
            'netnames': <String, Object?>{},
          },
          'top': <String, Object?>{
            'attributes': <String, Object?>{'top': '1'},
            'ports': <String, Object?>{
              'x0': <String, Object?>{
                'direction': 'input',
                'bits': <int>[2],
              },
              'x1': <String, Object?>{
                'direction': 'input',
                'bits': <int>[3],
              },
              'z': <String, Object?>{
                'direction': 'output',
                'bits': <int>[4],
              },
            },
            'cells': <String, Object?>{
              instance: _instance('thru', p: 2, q: 5),
              'g': _instance('gm', p: 3, q: 6),
              'g_and': <String, Object?>{
                'type': r'$and',
                'parameters': <String, Object?>{},
                'attributes': <String, Object?>{},
                'port_directions': <String, Object?>{
                  'A': 'input',
                  'B': 'input',
                  'Y': 'output',
                },
                'connections': <String, Object?>{
                  'A': <int>[5],
                  'B': <int>[6],
                  'Y': <int>[4],
                },
              },
            },
            'netnames': <String, Object?>{},
          },
        },
      };
      const gAnd = SelectedElement.cell(cellId: 'g_and');
      final dotted = NetlistModel.fromJson(netlist('g.u'));
      final graphs = _graphs(dotted, _top);
      final cone = crossingConeMembership(
        graphs,
        gAnd,
        mode: ConeOfInfluenceMode.fanin,
        depth: 1,
      );
      final paths = <String>[
        for (final node in cone.scopes.keys)
          if (node.moduleName == 'thru') node.canonicalPath(dotted),
      ];
      expect(paths, <String>['top.g.u', 'top.g.u']);
      expect(_draw(dotted, _top, gAnd, depth: 1), isNull);
      // With an instance name that keeps the paths apart, the cone draws,
      // each scope's wire under its own id.
      final apart = _draw(
        NetlistModel.fromJson(netlist('g_u')),
        _top,
        gAnd,
        depth: 1,
      )!;
      expect(
        apart.graph.edges.map((e) => e.id),
        containsAll(<String>['@top.g_u/e_2_0', '@top.g.u/e_2_0']),
      );
    });
  });

  group('a cone that climbs above its own scope', () {
    test("keeps the parent's ports apart from its own scope's", () {
      // top's input x0 renamed `a`, the name of mid's input: fan-in of mid's
      // port:a at depth 2 climbs to top (u_mid:a <- g_in:Y, level 1: g_in;
      // level 2: g_in:A <- top's port a). mid's own port:a is the root and
      // is drawn as the pin `top.u_mid:a` on mid's frame, so top's port must
      // not be drawn as `port:a`: the root's selection (`port:a`, no origin)
      // would light it instead.
      final json = _fixtureJson();
      final top =
          (json['modules']! as Map<String, Object?>)['top']!
              as Map<String, Object?>;
      final ports = top['ports']! as Map<String, Object?>;
      ports['a'] = ports.remove('x0');
      final renamed = NetlistModel.fromJson(json);
      final drawing = _draw(
        renamed,
        _mid,
        const SelectedElement.boundaryPort(portId: 'port:a', portName: 'a'),
        depth: 2,
      )!;
      expect(drawing.frames.single.id, 'top.u_mid');
      expect(drawing.frames.single.pins.map((p) => p.id), <String>[
        'top.u_mid:a',
      ]);
      expect(drawing.graph.cells.map((c) => c.id), <String>['top.g_in']);
      expect(
        <String>[
          for (final p in drawing.graph.boundaryPorts) '${p.id} ${p.name}',
        ],
        <String>['port:@top/a a'],
      );
      expect(
        drawing.origins['port:@top/a'],
        const ElementOrigin(scope: _top, localId: 'port:a'),
      );
      expect(
        <String>[
          for (final e in drawing.graph.edges)
            '${e.id} ${e.sourcePortId} ${e.targetPortId}',
        ],
        <String>[
          '@top/e_2_0 port:@top/a top.g_in:A',
          '@top/e_7_0 top.g_in:Y top.u_mid:a',
        ],
      );
      // The layout input names the port the same way.
      final input = buildElkConeLayoutInput(drawing.scopes);
      final root = (input['children']! as List).cast<Map<String, Object?>>();
      expect(root.map((n) => n['id']), contains('port:@top/a'));
      expect(root.map((n) => n['id']), isNot(contains('port:a')));
      expect(
        (input['edges']! as List).cast<Map<String, Object?>>().map(
          (e) => (e['sources']! as List).single,
        ),
        contains('port:@top/a'),
      );
    });
  });

  test('a cone that climbs draws its own scope as a frame in the parent', () {
    // Fan-out of g_and from scope u_mid at depth 2 climbs to top: top is the
    // outermost scope drawn, u_mid a frame in it whose id is the instance's
    // drawn id in top (`top.u_mid`); u_mid's own cells and its instance
    // u_leaf (the inner frame) keep their ids.
    final drawing = _draw(
      model,
      _mid,
      const SelectedElement.cell(cellId: 'g_and'),
      mode: ConeOfInfluenceMode.fanout,
      depth: 2,
    )!;
    expect(drawing.graph.cells.map((c) => c.id), <String>[
      'top.g_out',
      'g_and',
      'top.u_mid.u_leaf.g_leaf',
    ]);
    expect(drawing.frames.map((f) => f.id), <String>['top.u_mid', 'u_leaf']);
    expect(drawing.frames[1].parentId, 'top.u_mid');
    expect(
      drawing.origins['top.u_mid'],
      const ElementOrigin(scope: _top, localId: 'u_mid'),
    );
    expect(drawing.origins.containsKey('u_leaf'), isFalse);
    expect(
      <String>[
        for (final e in drawing.graph.edges)
          '${e.id} ${e.sourcePortId} ${e.targetPortId}',
      ],
      <String>[
        // top: u_mid:y -> g_out:A, through the pin on u_mid's frame.
        '@top/e_8_0 top.u_mid:y top.g_out:A',
        // u_mid's own wires keep their ids; port:y is now that frame pin.
        'e_6_0 g_and:Y u_leaf:i',
        'e_5_0 u_leaf:o top.u_mid:y',
        '@top.u_mid.u_leaf/e_2_0 u_leaf:i top.u_mid.u_leaf.g_leaf:A',
        '@top.u_mid.u_leaf/e_3_0 top.u_mid.u_leaf.g_leaf:Y u_leaf:o',
      ],
    );
    expect(drawing.graph.boundaryPorts, isEmpty);
  });
}
