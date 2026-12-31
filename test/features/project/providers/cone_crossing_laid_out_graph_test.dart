// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// currentLaidOutGraphProvider for a cone view that crosses module boundaries
// (netcrux#104), on the two-level fixture whose cones
// `cone_crossing_test.dart` derives by hand: a crossing cone is laid out as
// nested frames; Stay in this scope, and a cone that never leaves its scope,
// are laid out exactly as before netcrux#104, through the one-scope
// `ElkSubgraph`.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/interfaces/transitive_cone_resolver.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/cone_membership.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/transitive_cone_resolver_provider.dart';

NetlistModel? _injected;

class _StubLoadedNetlist extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => _injected;
}

/// Records what each path was asked to lay out, and lays every node out in a
/// row.
class _RecordingLayoutService extends ElkLayoutService {
  ElkSubgraph? lastOnly;
  Map<String, Object?>? lastConeInput;
  int scopeCalls = 0;
  int coneCalls = 0;

  @override
  Future<NetlistLayout> layout(
    Module module, {
    CellSymbolGeometries symbols = CellSymbolGeometries.none,
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    ElkSubgraph? only,
    FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
  }) async {
    lastOnly = only;
    scopeCalls++;
    return NetlistLayout(
      nodes: <NodePosition>[
        for (final (i, name) in module.cells.keys.indexed)
          if (only == null || only.cellIds.contains(name))
            NodePosition(
              id: name,
              bounds: BoundingBox(x: i * 100.0, y: 0, width: 80, height: 40),
            ),
      ],
      edges: const <EdgeRoute>[],
      bounds: const BoundingBox(x: 0, y: 0, width: 400, height: 40),
    );
  }

  @override
  Future<NetlistLayout> layoutCone(
    Map<String, Object?> input,
    NetlistLayout Function(String resultJson) parse,
  ) async {
    lastConeInput = input;
    coneCalls++;
    final nodes = <NodePosition>[];
    void walk(Map<String, Object?> container) {
      for (final child
          in (container['children'] as List<Object?>? ?? const <Object?>[])
              .cast<Map<String, Object?>>()) {
        nodes.add(
          NodePosition(
            id: child['id']! as String,
            bounds: BoundingBox(
              x: nodes.length * 100.0,
              y: 0,
              width: 80,
              height: 40,
            ),
          ),
        );
        walk(child);
      }
    }

    walk(input);
    return NetlistLayout(
      nodes: nodes,
      edges: const <EdgeRoute>[],
      bounds: BoundingBox(x: 0, y: 0, width: nodes.length * 100.0, height: 40),
    );
  }
}

void main() {
  late NetlistModel model;
  late ProviderContainer container;
  late _RecordingLayoutService service;

  setUpAll(() {
    model = NetlistModel.fromJson(
      jsonDecode(
            File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
          )
          as Map<String, Object?>,
    );
  });

  setUp(() {
    service = _RecordingLayoutService();
    _injected = model;
    container = ProviderContainer(
      overrides: <Override>[
        elkLayoutServiceProvider.overrideWithValue(service),
        loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
      ],
    );
    addTearDown(container.dispose);
    container.read(hierarchyTreeProvider.notifier).setModel(model);
  });

  Future<LaidOutGraph> laidOut() async {
    final sub = container.listen<AsyncValue<LaidOutGraph>>(
      currentLaidOutGraphProvider,
      (previous, next) {},
    );
    addTearDown(sub.close);
    return await container.read(currentLaidOutGraphProvider.future);
  }

  ConeViewRequest request(
    String cellId, {
    int? depth = 3,
    bool stayInScope = false,
  }) => ConeViewRequest(
    scope: container.read(hierarchyTreeProvider).selected!,
    root: SelectedElement.cell(cellId: cellId),
    depth: depth,
    stayInScope: stayInScope,
  );

  test('a crossing cone is laid out as nested frames', () async {
    container.read(coneViewProvider.notifier).show(request('g_out'));
    final result = await laidOut();
    expect(service.coneCalls, 1);
    expect(service.scopeCalls, 0);
    expect(result.cone?.frames.map((f) => f.id), <String>[
      'u_mid',
      'top.u_mid.u_leaf',
    ]);
    expect(result.graph.cells.map((c) => c.id), <String>[
      'g_in',
      'g_out',
      'top.u_mid.g_and',
      'top.u_mid.u_leaf.g_leaf',
    ]);
    expect(result.cone?.origins['top.u_mid.g_and']?.localId, 'g_and');
    expect(
      (service.lastConeInput!['layoutOptions']!
          as Map)['elk.hierarchyHandling'],
      'INCLUDE_CHILDREN',
    );
    // Described against the scope on show: top holds three cells.
    expect(result.cone?.scopeCellCount, 3);
  });

  test(
    'Stay in this scope gives the 2.0 cone, laid out as one scope',
    () async {
      container
          .read(coneViewProvider.notifier)
          .show(request('g_out', stayInScope: true));
      final result = await laidOut();
      expect(service.coneCalls, 0);
      expect(service.scopeCalls, 1);
      final graph = const SchematicGraphBuilder().build(
        model,
        const HierarchyNode(path: <String>[], moduleName: 'top'),
      );
      final expected = coneViewMembership(
        graph,
        const SelectedElement.cell(cellId: 'g_out'),
        direction: ConeViewDirection.fanIn,
        depth: 3,
      );
      expect(result.cone?.frames, isEmpty);
      expect(result.cone?.origins, isEmpty);
      expect(
        result.graph.cells.map((c) => c.id).toSet(),
        expected.highlightedCellIds,
      );
      expect(service.lastOnly?.cellIds, expected.highlightedCellIds);
      expect(
        service.lastOnly?.boundaryPortIds,
        expected.highlightedBoundaryPortIds,
      );
    },
  );

  test('the switch moves between the two forms', () async {
    container.read(coneViewProvider.notifier).show(request('g_out'));
    expect((await laidOut()).cone?.frames, hasLength(2));
    container.read(coneViewProvider.notifier).setStayInScope(true);
    expect((await laidOut()).cone?.frames, isEmpty);
    container.read(coneViewProvider.notifier).setStayInScope(false);
    expect((await laidOut()).cone?.frames, hasLength(2));
  });

  test('a cone that never leaves its scope is laid out as before', () async {
    // Fan-in of g_in at depth 1: g_in:A <- port:x0, top's own port. Nothing
    // to cross, so the one-scope path lays it out with the same subgraph
    // Stay in this scope would.
    container.read(coneViewProvider.notifier).show(request('g_in', depth: 1));
    final result = await laidOut();
    expect(service.coneCalls, 0);
    expect(result.cone?.frames, isEmpty);
    expect(service.lastOnly?.cellIds, <String>{'g_in'});
    expect(service.lastOnly?.boundaryPortIds, <String>{'port:x0'});
  });

  test('a crossing cone that cannot be drawn across modules says so', () async {
    // The collision case of cone_drawing_test: top gains a cell literally
    // named `top.u_mid.g_and`, the drawn id of mid's g_and. The cone of
    // g_out at depth 3 crosses, cannot be drawn across modules, and is laid
    // out in one scope; the extent records it, so the bar can show Stay in
    // this scope on instead of a crossing it does not draw.
    final json =
        jsonDecode(
              File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
            )
            as Map<String, Object?>;
    final top =
        (json['modules']! as Map<String, Object?>)['top']!
            as Map<String, Object?>;
    (top['cells']!
        as Map<String, Object?>)['top.u_mid.g_and'] = <String, Object?>{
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
    _injected = clashing;
    container
      ..invalidate(loadedNetlistProvider)
      ..read(hierarchyTreeProvider.notifier).setModel(clashing);
    container.read(coneViewProvider.notifier).show(request('g_out'));
    final result = await laidOut();
    expect(service.coneCalls, 0);
    expect(service.scopeCalls, 1);
    expect(result.cone?.frames, isEmpty);
    expect(result.cone?.crossingFellBack, isTrue);
    expect(result.cone?.request.stayInScope, isFalse);
    // The same cone without the clash crosses and does not fall back; nor
    // does a cone that never left its scope, nor Stay in this scope.
    _injected = model;
    container
      ..invalidate(loadedNetlistProvider)
      ..read(hierarchyTreeProvider.notifier).setModel(model);
    container.read(coneViewProvider.notifier).show(request('g_out'));
    expect((await laidOut()).cone?.crossingFellBack, isFalse);
    container.read(coneViewProvider.notifier).show(request('g_in', depth: 1));
    expect((await laidOut()).cone?.crossingFellBack, isFalse);
    container
        .read(coneViewProvider.notifier)
        .show(request('g_out', stayInScope: true));
    expect((await laidOut()).cone?.crossingFellBack, isFalse);
  });

  test('All levels with no resolver bound shows the scope whole', () async {
    // No transitive resolver is bound in open core: the scope is shown
    // whole, as in 2.0, whatever Stay in this scope says.
    container
        .read(coneViewProvider.notifier)
        .show(request('g_out', depth: null));
    final result = await laidOut();
    expect(service.coneCalls, 0);
    expect(result.cone, isNull);
  });

  group('All levels with a resolver bound', () {
    late _WalkResolver resolver;

    setUp(() {
      resolver = _WalkResolver();
      container = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWithValue(service),
          loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
          transitiveConeResolverProvider.overrideWithValue(resolver),
        ],
      );
      addTearDown(container.dispose);
      container.read(hierarchyTreeProvider.notifier).setModel(model);
    });

    test(
      'crosses module boundaries and is laid out as nested frames',
      () async {
        container
            .read(coneViewProvider.notifier)
            .show(request('g_out', depth: null));
        final result = await laidOut();
        expect(resolver.crossingCalls, 1);
        expect(resolver.oneScopeCalls, 0);
        expect(service.coneCalls, 1);
        expect(result.cone?.request.isTransitive, isTrue);
        expect(result.cone?.crossingFellBack, isFalse);
        expect(result.cone?.frames.map((f) => f.id), <String>[
          'u_mid',
          'top.u_mid.u_leaf',
        ]);
        // The whole fan-in cone of g_out (cone_crossing_test, depth 4): x2 is
        // not in it, since p feeds q, not y.
        expect(
          result.graph.boundaryPorts.map((b) => b.id).toSet(),
          <String>{'port:x0', 'port:x1'},
        );
      },
    );

    test(
      'Stay in this scope walks one scope with the resolver, as before',
      () async {
        container
            .read(coneViewProvider.notifier)
            .show(request('g_out', depth: null, stayInScope: true));
        final result = await laidOut();
        expect(resolver.crossingCalls, 0);
        expect(resolver.oneScopeCalls, 1);
        expect(service.coneCalls, 0);
        expect(result.cone?.frames, isEmpty);
        // u_mid stepped through as one cell reaches x2 too.
        expect(service.lastOnly?.boundaryPortIds, <String>{
          'port:x0',
          'port:x1',
          'port:x2',
        });
      },
    );

    test('a cone that never leaves its scope is the one-scope walk', () async {
      container
          .read(coneViewProvider.notifier)
          .show(request('g_in', depth: null));
      final result = await laidOut();
      expect(resolver.crossingCalls, 1);
      expect(resolver.oneScopeCalls, 1);
      expect(service.coneCalls, 0);
      expect(result.cone?.frames, isEmpty);
      expect(service.lastOnly?.cellIds, <String>{'g_in'});
    });
  });
}

/// A resolver over the open core's own walks with no depth limit: the cone
/// in one scope (`coneMembership`) and across module boundaries
/// (`crossingConeMembership`), counting each.
class _WalkResolver implements TransitiveConeResolver {
  int oneScopeCalls = 0;
  int crossingCalls = 0;

  @override
  Future<TraceOverlay> resolve(
    SchematicGraph graph,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  ) async {
    oneScopeCalls++;
    return coneMembership(graph, root, mode: mode, depth: 1 << 20);
  }

  @override
  Future<CrossingCone> resolveCrossing(
    ConeScopeGraphs graphs,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  ) async {
    crossingCalls++;
    return crossingConeMembership(graphs, root, mode: mode, depth: null);
  }
}
