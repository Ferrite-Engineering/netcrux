// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/interfaces/transitive_cone_resolver.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/port_anchor.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/domain/models/trace/crossing_cone.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/services/custom_cell_symbols/cell_symbol_geometry_provider.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/transitive_cone_resolver_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/schematic_scope_corpus.dart';

/// Scripted [ElkSolver] that emits a deterministic row-of-boxes layout for
/// whatever input the service hands it. Mirrors the pipeline integration
/// tests so the laid-out-graph pipeline can be exercised without an engine.
class _DeterministicSolver implements ElkSolver {
  @override
  String get engineDescription => 'deterministic';

  @override
  String solve(String inputJson) {
    final input = jsonDecode(inputJson) as Map<String, Object?>;
    final children = (input['children'] as List<Object?>?) ?? const <Object?>[];
    final nodes = <Map<String, Object?>>[
      for (var i = 0; i < children.length; i++)
        <String, Object?>{
          'id': (children[i]! as Map<String, Object?>)['id'],
          'x': 50.0 + (i * 100),
          'y': 50.0,
          'width': 80.0,
          'height': 32.0,
        },
    ];
    return jsonEncode(<String, Object?>{
      'id': 'root',
      'x': 0.0,
      'y': 0.0,
      'width': 50.0 + (children.length * 100) + 50.0,
      'height': 132.0,
      'children': nodes,
      'edges': <Map<String, Object?>>[],
    });
  }

  @override
  void dispose() {}
}

NetlistModel _loadFixture(String name) {
  final raw = File(
    'test/fixtures/verilog/$name.expected.json',
  ).readAsStringSync();
  return NetlistModel.fromJson(jsonDecode(raw) as Map<String, Object?>);
}

/// Tracks the static netlist injected through [_container]. Used by
/// [_StubLoadedNetlist] inside the override because Riverpod's
/// override-with constructs the notifier without arguments.
NetlistModel? _injectedNetlist;

ProviderContainer _container({NetlistModel? netlist}) {
  _injectedNetlist = netlist;
  return ProviderContainer(
    overrides: <Override>[
      elkLayoutServiceProvider.overrideWith((ref) {
        final service = ElkLayoutService(
          solverFactory: _DeterministicSolver.new,
        );
        ref.onDispose(service.dispose);
        return service;
      }),
      // Replace LoadedNetlist with a stub that yields the supplied
      // model from build() directly. Without this, the default
      // notifier's async path would resolve to null and overwrite
      // any setModel() the test made synchronously.
      loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
    ],
  );
}

/// Lays every node out in a row and remembers the symbols it was given, and
/// records each schematic it builds ([schematicScope], where [prep] says).
class _RecordingLayoutService extends ElkLayoutService {
  _RecordingLayoutService({super.prep});

  CellSymbolGeometries lastSymbols = CellSymbolGeometries.none;
  ElkSubgraph? lastOnly;
  FanoutSummaryOptions? lastFanout;
  Module? lastModule;
  int calls = 0;

  /// Advanced by a test once a turn of the event loop, to place each call.
  int turns = 0;

  int schematicCalls = 0;
  SchematicScope? lastSchematic;
  Object? schematicError;
  int? turnsAtSchematicStart;
  int? turnsAtSchematicEnd;
  final Completer<void> schematicStarted = Completer<void>();
  final Completer<void> schematicEnded = Completer<void>();

  @override
  Future<SchematicScope> schematicScope(
    NetlistModel model,
    Module scope, {
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
  }) async {
    schematicCalls++;
    turnsAtSchematicStart = turns;
    if (!schematicStarted.isCompleted) schematicStarted.complete();
    try {
      return lastSchematic = await super.schematicScope(
        model,
        scope,
        liberty: liberty,
      );
    } on Object catch (error) {
      schematicError = error;
      rethrow;
    } finally {
      turnsAtSchematicEnd = turns;
      if (!schematicEnded.isCompleted) schematicEnded.complete();
    }
  }

  @override
  Future<NetlistLayout> layout(
    Module module, {
    CellSymbolGeometries symbols = CellSymbolGeometries.none,
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    ElkSubgraph? only,
    FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
  }) async {
    lastSymbols = symbols;
    lastOnly = only;
    lastFanout = fanout;
    lastModule = module;
    calls++;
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
}

/// The high-fanout settings [_FanoutSettings] reports.
AppSettings _injectedSettings = const AppSettings.defaults();

class _FanoutSettings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => _injectedSettings;
}

class _StubLoadedNetlist extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => _injectedNetlist;
}

class _ThrowingLoadedNetlist extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async {
    throw const LoadedNetlistException(
      'Yosys is not available: not found on PATH',
    );
  }
}

void main() {
  group('currentLaidOutGraphProvider', () {
    test('returns LaidOutGraph.empty when no model is loaded', () async {
      final container = _container();
      addTearDown(container.dispose);
      // Keep the auto-dispose provider alive while we await its
      // future — without an active listener the provider would
      // dispose mid-build and emit "disposed during loading state".
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      final result = await container.read(currentLaidOutGraphProvider.future);
      expect(result, LaidOutGraph.empty);
    });

    test('returns LaidOutGraph.empty when a model is loaded but no scope '
        'is selected', () async {
      final model = _loadFixture('and2');
      final container = _container(netlist: model);
      addTearDown(container.dispose);
      // Don't promote a selection — leave HierarchyTreeNotifier in
      // its initial empty state.
      // Keep the auto-dispose provider alive while we await its
      // future — without an active listener the provider would
      // dispose mid-build and emit "disposed during loading state".
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      final result = await container.read(currentLaidOutGraphProvider.future);
      expect(result, LaidOutGraph.empty);
    });

    test('lays the scope out with the saved high-fanout limit and grouping, '
        'and again when they change', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final model = _loadFixture('and2');
      final service = _RecordingLayoutService();
      _injectedNetlist = model;
      _injectedSettings = const AppSettings.defaults().copyWith(
        fanoutSummaryLimit: 64,
        fanoutGroupBy: FanoutGroupBy.module,
      );
      final container = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWithValue(service),
          loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
          appSettingsProvider.overrideWith(_FanoutSettings.new),
        ],
      );
      addTearDown(container.dispose);
      await container.read(appSettingsProvider.future);
      container.read(hierarchyTreeProvider.notifier).setModel(model);
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      await container.read(currentLaidOutGraphProvider.future);
      expect(
        service.lastFanout,
        const FanoutSummaryOptions(limit: 64, groupBy: FanoutGroupBy.module),
      );

      await container
          .read(appSettingsProvider.notifier)
          .setFanoutSummaryLimit(0);
      await container.read(currentLaidOutGraphProvider.future);
      expect(service.lastFanout?.enabled, isFalse);
    });

    test('builds + lays out the top scope of the and2 fixture', () async {
      final model = _loadFixture('and2');
      final container = _container(netlist: model);
      addTearDown(container.dispose);
      final tree = container.read(hierarchyTreeProvider.notifier)
        ..setModel(model);
      expect(tree, isNotNull);
      // Keep the auto-dispose provider alive while we await its
      // future — without an active listener the provider would
      // dispose mid-build and emit "disposed during loading state".
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      final result = await container.read(currentLaidOutGraphProvider.future);
      expect(result.isEmpty, isFalse);
      expect(result.graph.moduleName, 'and2');
      expect(result.graph.cells, hasLength(1));
      // The deterministic host places one node per (cell + boundary
      // port) — one cell + three boundary ports.
      expect(result.layout.nodes, hasLength(4));
    });

    test('lays a symbol-bearing cell out in its symbol and lists the pins '
        'its anchors name', () async {
      final model = _loadFixture('and2');
      final cell = model.topModule!.cells.values.single;
      final container = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWith((ref) {
            final service = _RecordingLayoutService();
            ref.onDispose(service.dispose);
            return service;
          }),
          loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
          cellSymbolGeometriesProvider.overrideWithValue(
            CellSymbolGeometries(<String, CellSymbolGeometry>{
              cell.type: const CellSymbolGeometry(
                aspect: 2,
                anchors: <String, PortAnchor>{
                  'A': PortAnchor(x: 0, y: 0.5, side: PortAnchorSide.left),
                  // Names no pin of the cell: no label, no guess.
                  'Z': PortAnchor(x: 1, y: 0.5, side: PortAnchorSide.right),
                },
              ),
            }),
          ),
        ],
      );
      _injectedNetlist = model;
      addTearDown(container.dispose);
      container.read(hierarchyTreeProvider.notifier).setModel(model);
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      final result = await container.read(currentLaidOutGraphProvider.future);
      expect(result.symbolCells, <String, Set<String>>{
        cell.name: <String>{'A'},
      });
      final service =
          container.read(elkLayoutServiceProvider) as _RecordingLayoutService;
      expect(service.lastSymbols[cell.type]?.aspect, 2);
    });

    test('propagates LoadedNetlistException so the schematic surfaces '
        'the elaboration error instead of an empty graph', () async {
      // Override loadedNetlistProvider with a stub that throws the
      // same exception the real pipeline emits when yosys is missing.
      // Without the rethrow, currentLaidOutGraphProvider would
      // silently return LaidOutGraph.empty and the canvas would
      // paint blank.
      final container = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWith((ref) {
            final service = ElkLayoutService(
              solverFactory: _DeterministicSolver.new,
            );
            ref.onDispose(service.dispose);
            return service;
          }),
          loadedNetlistProvider.overrideWith(_ThrowingLoadedNetlist.new),
        ],
      );
      addTearDown(container.dispose);
      // Listen to both providers so they stay alive long enough for
      // the rebuild cascade to settle.
      final loadedSub = container.listen<AsyncValue<NetlistModel?>>(
        loadedNetlistProvider,
        (previous, next) {},
      );
      addTearDown(loadedSub.close);
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      // Pump the event loop until both providers have settled. The
      // throwing build() resolves on the next microtask; the laid-out
      // graph rebuild follows synchronously thereafter.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final asyncValue = container.read(currentLaidOutGraphProvider);
      expect(asyncValue.hasError, isTrue);
      expect(
        asyncValue.error,
        isA<LoadedNetlistException>().having(
          (e) => e.message,
          'message',
          contains('Yosys'),
        ),
      );
    });

    test('returns empty when the selected scope cannot resolve', () async {
      final model = _loadFixture('and2');
      final container = _container(netlist: model);
      addTearDown(container.dispose);
      // Force-select a node that doesn't resolve in this model.
      final notifier = container.read(hierarchyTreeProvider.notifier)
        ..setModel(model)
        ..selectScope(
          const HierarchyNode(path: <String>[], moduleName: 'gone'),
        );
      expect(notifier, isNotNull);
      // Keep the auto-dispose provider alive while we await its
      // future — without an active listener the provider would
      // dispose mid-build and emit "disposed during loading state".
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      final result = await container.read(currentLaidOutGraphProvider.future);
      expect(result, LaidOutGraph.empty);
    });
  });

  group("currentLaidOutGraphProvider builds the scope's schematic through "
      'the layout service', () {
    // After Lay out anyway a large scope's schematic was built on the UI
    // isolate in one piece, and froze the window (netcrux#97). The provider
    // now has the service build it, in steps with the event loop free
    // between them, and lays out the module that build gives.
    late _RecordingLayoutService service;
    late ProviderContainer container;
    Timer? ticking;

    /// Selects the `chain` scope of an [n]-inverter chain, and starts
    /// counting the event loop's turns on [service].
    void open(int n) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final model = inverterChain(n);
      _injectedNetlist = model;
      // Every scope in steps, with a pause after every one.
      service = _RecordingLayoutService(
        prep: const ElkLayoutPrep.offIsolate(
          inlineBelow: 0,
          sliceBudget: Duration.zero,
        ),
      );
      container = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWithValue(service),
          loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
        ],
      );
      container.read(hierarchyTreeProvider.notifier).setModel(model);
      void tick() {
        service.turns++;
        ticking = Timer(Duration.zero, tick);
      }

      ticking = Timer(Duration.zero, tick);
      addTearDown(() => ticking?.cancel());
    }

    /// Keeps the provider alive and starts its build.
    Future<LaidOutGraph> laidOut() {
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      return container.read(currentLaidOutGraphProvider.future);
    }

    test('a 2,500-cell scope: built once, in steps with the event loop '
        'turning, then the graph and module of that build laid out', () async {
      open(2500);
      addTearDown(container.dispose);
      final result = await laidOut();

      expect(service.schematicCalls, 1);
      final built = service.lastSchematic!;
      // 2,500 cells and 2,501 nets at 512 a step are four or five steps of
      // each walk over them, and a zero budget pauses after every one.
      expect(
        service.turnsAtSchematicEnd! - service.turnsAtSchematicStart!,
        greaterThanOrEqualTo(20),
      );
      expect(service.calls, 1);
      expect(result.graph, same(built.graph));
      expect(result.graph.cells, hasLength(2500));
      expect(service.lastModule, same(built.module));
    });

    test('Cancel during the build ends the provider in '
        'LayoutCancelledException, and nothing is laid out', () async {
      open(20000);
      addTearDown(container.dispose);
      final pending = laidOut();
      // Caught here so the error is not reported unhandled before the
      // expectation below reads it.
      Object? failure;
      final settled = pending.then<void>(
        (_) {},
        onError: (Object e) {
          failure = e;
        },
      );
      await Future.any(<Future<void>>[
        service.schematicStarted.future,
        settled,
      ]);
      expect(
        service.schematicCalls,
        1,
        reason: 'the provider builds the schematic through the service',
      );
      await Future<void>.delayed(Duration.zero);
      expect(service.hasLayoutInFlight, isTrue);
      service.cancelInFlightLayout();
      await settled;

      expect(failure, isA<LayoutCancelledException>());
      expect(service.schematicError, isA<LayoutCancelledException>());
      expect(service.calls, 0);
      expect(service.hasLayoutInFlight, isFalse);
    });

    test('closing the tab during the build abandons it', () async {
      open(20000);
      final pending = laidOut();
      unawaited(pending.then<void>((_) {}, onError: (Object _) {}));
      await Future.any(<Future<void>>[
        service.schematicStarted.future,
        pending.then<void>((_) {}, onError: (Object _) {}),
      ]);
      expect(service.schematicCalls, 1);
      await Future<void>.delayed(Duration.zero);
      container.dispose();
      await service.schematicEnded.future;

      expect(service.schematicError, isA<LayoutCancelledException>());
      expect(service.calls, 0);
      expect(service.hasLayoutInFlight, isFalse);
    });
  });

  group('currentLaidOutGraphProvider in a cone view', () {
    // large_chain is din -> u_inv_0 -> ... -> u_inv_31 -> dout, one net per
    // link, so a cone of depth d around u_inv_i is the d inverters on either
    // side: the expectations follow from the chain, not from the walk.
    late NetlistModel model;
    late ProviderContainer container;
    late _RecordingLayoutService service;

    Future<LaidOutGraph> laidOut() async {
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) {},
      );
      addTearDown(sub.close);
      return await container.read(currentLaidOutGraphProvider.future);
    }

    ProviderContainer build({TransitiveConeResolver? resolver}) {
      service = _RecordingLayoutService();
      final c = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWithValue(service),
          loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
          if (resolver != null)
            transitiveConeResolverProvider.overrideWithValue(resolver),
        ],
      );
      _injectedNetlist = model;
      addTearDown(c.dispose);
      c.read(hierarchyTreeProvider.notifier).setModel(model);
      return c;
    }

    ConeViewRequest request(
      String cellId, {
      ConeViewDirection direction = ConeViewDirection.fanIn,
      int? depth = 2,
    }) => ConeViewRequest(
      scope: container.read(hierarchyTreeProvider).selected!,
      root: SelectedElement.cell(cellId: cellId),
      direction: direction,
      depth: depth,
    );

    setUp(() => model = _loadFixture('large_chain'));

    test('lays out only the fan-in cone, under the scope ids', () async {
      container = build();
      container.read(coneViewProvider.notifier).show(request('u_inv_10'));
      final result = await laidOut();
      expect(result.graph.cells.map((c) => c.id).toSet(), <String>{
        'u_inv_8',
        'u_inv_9',
        'u_inv_10',
      });
      expect(result.graph.edges, hasLength(2));
      expect(service.lastOnly?.cellIds, <String>{
        'u_inv_8',
        'u_inv_9',
        'u_inv_10',
      });
      expect(
        service.lastOnly?.edgeIds,
        result.graph.edges.map((e) => e.id).toSet(),
      );
      expect(result.layout.nodes, hasLength(3));
      expect(result.cone?.scopeCellCount, 32);
      expect(result.cone?.request, request('u_inv_10'));
    });

    test('fan-in and fan-out takes both sides', () async {
      container = build();
      container
          .read(coneViewProvider.notifier)
          .show(
            request(
              'u_inv_10',
              direction: ConeViewDirection.fanInAndFanOut,
              depth: 1,
            ),
          );
      final result = await laidOut();
      expect(result.graph.cells.map((c) => c.id).toSet(), <String>{
        'u_inv_9',
        'u_inv_10',
        'u_inv_11',
      });
    });

    test('a cone of another scope leaves this one whole', () async {
      container = build();
      container
          .read(coneViewProvider.notifier)
          .show(
            const ConeViewRequest(
              scope: HierarchyNode(path: <String>['u_x'], moduleName: 'm'),
              root: SelectedElement.cell(cellId: 'u_inv_10'),
            ),
          );
      final result = await laidOut();
      expect(result.graph.cells, hasLength(32));
      expect(result.cone, isNull);
      expect(service.lastOnly, isNull);
    });

    test('every level with no resolver bound shows the whole scope', () async {
      container = build();
      container
          .read(coneViewProvider.notifier)
          .show(request('u_inv_31', depth: null));
      final result = await laidOut();
      expect(result.graph.cells, hasLength(32));
      expect(result.cone, isNull);
    });

    test('every level walks with the bound resolver, root anchored', () async {
      final resolver = _ChainResolver();
      container = build(resolver: resolver);
      container
          .read(coneViewProvider.notifier)
          .show(request('u_inv_31', depth: null));
      final result = await laidOut();
      expect(resolver.modes, <ConeOfInfluenceMode>[ConeOfInfluenceMode.fanin]);
      expect(result.graph.cells.map((c) => c.id).toSet(), <String>{
        'u_inv_30',
        'u_inv_31',
      });
      expect(result.cone?.request.isTransitive, isTrue);
    });

    test('leaving the cone view lays the whole scope out again', () async {
      container = build();
      container.read(coneViewProvider.notifier).show(request('u_inv_10'));
      expect((await laidOut()).graph.cells, hasLength(3));
      container.read(coneViewProvider.notifier).exit();
      final result = await laidOut();
      expect(result.graph.cells, hasLength(32));
      expect(result.cone, isNull);
      expect(service.lastOnly, isNull);
    });
  });

  group('currentLaidOutGraphProvider and the hierarchy panel', () {
    // A layout that outlasts a frame swaps the canvas for the progress view
    // and mounts it again, and the remounted canvas takes keyboard focus. So
    // typing in the Hierarchy filter, or expanding a row, must not lay the
    // scope out again (netcrux#80).
    late ProviderContainer container;
    late _RecordingLayoutService service;
    late List<AsyncValue<LaidOutGraph>> states;

    setUp(() {
      final model = _loadFixture('large_chain');
      service = _RecordingLayoutService();
      _injectedNetlist = model;
      container = ProviderContainer(
        overrides: <Override>[
          elkLayoutServiceProvider.overrideWithValue(service),
          loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
        ],
      );
      addTearDown(container.dispose);
      container.read(hierarchyTreeProvider.notifier).setModel(model);
      states = <AsyncValue<LaidOutGraph>>[];
      final sub = container.listen<AsyncValue<LaidOutGraph>>(
        currentLaidOutGraphProvider,
        (previous, next) => states.add(next),
      );
      addTearDown(sub.close);
    });

    test('typing in the filter lays nothing out again', () async {
      await container.read(currentLaidOutGraphProvider.future);
      expect(service.calls, 1);
      states.clear();

      final tree = container.read(hierarchyTreeProvider.notifier);
      for (final text in <String>['u', 'u_', 'u_i', 'u_inv']) {
        tree.setFilterText(text);
        await container.read(currentLaidOutGraphProvider.future);
      }

      expect(container.read(hierarchyTreeProvider).filterText, 'u_inv');
      expect(service.calls, 1);
      expect(states, isEmpty, reason: 'no loading state, no new value');
    });

    test('expanding and collapsing a row lays nothing out again', () async {
      await container.read(currentLaidOutGraphProvider.future);
      states.clear();

      final top = container.read(hierarchyTreeProvider).selected!;
      container.read(hierarchyTreeProvider.notifier)
        ..collapseScope(top)
        ..expandScope(top);
      await container.read(currentLaidOutGraphProvider.future);

      expect(service.calls, 1);
      expect(states, isEmpty);
    });

    test('selecting another scope still lays it out', () async {
      await container.read(currentLaidOutGraphProvider.future);
      container
          .read(hierarchyTreeProvider.notifier)
          .selectScope(
            const HierarchyNode(path: <String>['u_x'], moduleName: 'm'),
          );
      await container.read(currentLaidOutGraphProvider.future);
      expect(states.any((s) => s.isLoading), isTrue);
    });
  });
}

/// Answers every walk with u_inv_30 alone, and records the modes asked for:
/// the provider must add the root's own anchor to whatever comes back.
class _ChainResolver implements TransitiveConeResolver {
  final List<ConeOfInfluenceMode> modes = <ConeOfInfluenceMode>[];

  @override
  Future<TraceOverlay> resolve(
    SchematicGraph graph,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  ) async {
    modes.add(mode);
    return const TraceOverlay(
      mode: TraceOverlayMode.fanin,
      highlightedCellIds: <String>{'u_inv_30'},
      highlightedEdgeIds: <String>{},
      highlightedBoundaryPortIds: <String>{},
    );
  }

  /// large_chain is one flat module: the crossing walk never leaves it, so
  /// the provider lays out [resolve]'s cone, as with Stay in this scope.
  @override
  Future<CrossingCone> resolveCrossing(
    ConeScopeGraphs graphs,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  ) async => CrossingCone(
    scope: graphs.scope,
    scopes: {graphs.scope: const ConeScopeMembers()},
  );
}
