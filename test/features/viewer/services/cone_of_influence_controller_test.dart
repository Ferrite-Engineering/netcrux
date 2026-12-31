// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/interfaces/transitive_cone_resolver.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/domain/models/trace/crossing_cone.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/liberty_cell_providers.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/features/viewer/services/cone_of_influence_controller.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/schematic/cone_of_influence_service_provider.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/transitive_cone_resolver_provider.dart';

import '../../../helpers/telemetry_test_overrides.dart';

/// `driver -> sink` over net 1, laid out at distinct positions so the cone
/// has real bounds to frame.
LaidOutGraph _fixture() => const LaidOutGraph(
  graph: SchematicGraph(
    moduleName: 'top',
    cells: <SchematicCell>[
      SchematicCell(
        id: 'driver',
        kind: CellKind.generic,
        type: 'src',
        ports: <SchematicPort>[],
      ),
      SchematicCell(
        id: 'sink',
        kind: CellKind.generic,
        type: 'dst',
        ports: <SchematicPort>[],
      ),
    ],
    boundaryPorts: <SchematicBoundaryPort>[],
    edges: <SchematicEdge>[],
  ),
  layout: NetlistLayout(
    bounds: BoundingBox(x: 0, y: 0, width: 300, height: 100),
    nodes: <NodePosition>[
      NodePosition(
        id: 'driver',
        bounds: BoundingBox(x: 0, y: 0, width: 60, height: 40),
      ),
      NodePosition(
        id: 'sink',
        bounds: BoundingBox(x: 200, y: 10, width: 60, height: 40),
      ),
    ],
    edges: <EdgeRoute>[],
  ),
);

/// Returns a fixed overlay so the controller's compute → paint → frame
/// wiring is exercised without the Pro BFS implementation.
class _FakeConeService implements ConeOfInfluenceService {
  const _FakeConeService(this._overlay);
  final TraceOverlay _overlay;

  @override
  TraceOverlay compute(ConeOfInfluenceRequest request) => _overlay;

  @override
  Future<TraceOverlay> computeAsync(ConeOfInfluenceRequest request) async =>
      _overlay;
}

const _coneOverlay = TraceOverlay(
  mode: TraceOverlayMode.fanout,
  highlightedCellIds: <String>{'driver', 'sink'},
  highlightedEdgeIds: <String>{},
  highlightedBoundaryPortIds: <String>{},
);

ProviderContainer _container({
  LaidOutGraph? laidOut,
  ConeOfInfluenceService? service,
}) {
  final container = ProviderContainer(
    overrides: [
      currentLaidOutGraphProvider.overrideWith(
        (ref) => laidOut ?? Completer<LaidOutGraph>().future,
      ),
      if (service != null)
        coneOfInfluenceServiceProvider.overrideWithValue(service),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  // The controller's fit-to-cone reads the canvas GlobalKey's currentContext,
  // which touches WidgetsBinding.instance — initialize the test binding so
  // that access returns null (no canvas mounted) instead of throwing.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ConeOfInfluenceController.coneBounds', () {
    test('unions the bounds of every cone cell', () {
      final bounds = ConeOfInfluenceController.coneBounds(
        _fixture(),
        <String>{'driver', 'sink'},
      );
      // driver (0,0,60,40) ∪ sink (200,10,60,40) = (0,0,260,50).
      expect(bounds, isNotNull);
      expect(bounds!.x, 0);
      expect(bounds.y, 0);
      expect(bounds.width, 260);
      expect(bounds.height, 50);
    });

    test('ignores ids with no laid-out node; null when none resolve', () {
      final bounds = ConeOfInfluenceController.coneBounds(
        _fixture(),
        <String>{'driver', 'ghost'},
      );
      expect(bounds!.width, 60); // only driver contributes
      expect(
        ConeOfInfluenceController.coneBounds(_fixture(), <String>{'ghost'}),
        isNull,
      );
    });
  });

  group('ConeOfInfluenceController.run', () {
    test('paints the cone and returns its cell count', () async {
      final container = _container(
        laidOut: _fixture(),
        service: const _FakeConeService(_coneOverlay),
      );
      container
          .read(selectedElementProvider.notifier)
          .select(const SelectedElement.cell(cellId: 'driver'));

      final count = await ConeOfInfluenceController.fromContainer(
        container,
      ).run(ConeOfInfluenceMode.fanout);

      expect(count, 2);
      final overlay = container.read(traceOverlayProvider);
      expect(
        overlay.highlightedCellIds,
        containsAll(<String>['driver', 'sink']),
      );
    });

    test('returns null and leaves the overlay untouched with no selection', () {
      final container = _container(
        laidOut: _fixture(),
        service: const _FakeConeService(_coneOverlay),
      );
      expect(
        ConeOfInfluenceController.fromContainer(
          container,
        ).run(ConeOfInfluenceMode.fanin),
        completion(isNull),
      );
      expect(container.read(traceOverlayProvider).isEmpty, isTrue);
    });

    test('returns null when nothing is laid out yet', () {
      final container = _container(
        service: const _FakeConeService(_coneOverlay),
      );
      container
          .read(selectedElementProvider.notifier)
          .select(const SelectedElement.cell(cellId: 'driver'));
      expect(
        ConeOfInfluenceController.fromContainer(
          container,
        ).run(ConeOfInfluenceMode.fanin),
        completion(isNull),
      );
    });
  });

  group('across module boundaries (netcrux#104)', () {
    // The two-level fixture, top selected, laid out whole.
    late NetlistModel model;
    late LaidOutGraph whole;
    const top = HierarchyNode(path: <String>[], moduleName: 'top');

    setUpAll(() {
      model = NetlistModel.fromJson(
        jsonDecode(
              File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
            )
            as Map<String, Object?>,
      );
      whole = LaidOutGraph(
        graph: const SchematicGraphBuilder().build(model, top),
        layout: const NetlistLayout(
          nodes: <NodePosition>[
            NodePosition(
              id: 'g_out',
              bounds: BoundingBox(x: 0, y: 0, width: 60, height: 40),
            ),
          ],
          edges: <EdgeRoute>[],
          bounds: BoundingBox(x: 0, y: 0, width: 60, height: 40),
        ),
      );
    });

    ({ProviderContainer container, _RecordingConeService service}) rig({
      LaidOutGraph? laidOut,
      TraceOverlay overlay = _coneOverlay,
      List<Override> overrides = const <Override>[],
      NetlistModel? design,
      SelectedElement selection = const SelectedElement.cell(cellId: 'g_out'),
    }) {
      final service = _RecordingConeService(overlay);
      final container = ProviderContainer(
        overrides: [
          ...netcruxTelemetryTestOverrides(),
          currentLaidOutGraphProvider.overrideWith(
            (ref) async => laidOut ?? whole,
          ),
          coneOfInfluenceServiceProvider.overrideWithValue(service),
          libertyCellSymbolsProvider.overrideWith(
            (ref) async => LibertyCellSymbols.none,
          ),
          ...overrides,
        ],
      );
      addTearDown(container.dispose);
      container.read(hierarchyTreeProvider.notifier).setModel(design ?? model);
      container.read(selectedElementProvider.notifier).select(selection);
      return (container: container, service: service);
    }

    test(
      'on the whole scope the request carries the graphs to cross',
      () async {
        final (:container, :service) = rig();
        await container.read(currentLaidOutGraphProvider.future);
        await ConeOfInfluenceController.fromContainer(
          container,
        ).run(ConeOfInfluenceMode.fanin);
        final crossing = service.last!.crossing;
        expect(crossing, isNotNull);
        expect(crossing!.scope, top);
        expect(crossing.model, same(model));
        // The scope's own graph is the one on the canvas, not a second build.
        expect(crossing.graphOf(top), same(whole.graph));
      },
    );

    test('Stay in this scope, chosen in the tab, keeps the trace in the '
        'scope', () async {
      final (:container, :service) = rig();
      await container.read(currentLaidOutGraphProvider.future);
      container.read(coneViewProvider.notifier)
        ..show(
          const ConeViewRequest(
            scope: top,
            root: SelectedElement.cell(cellId: 'g_out'),
            stayInScope: true,
          ),
        )
        ..exit();
      await ConeOfInfluenceController.fromContainer(
        container,
      ).run(ConeOfInfluenceMode.fanin);
      expect(service.last!.crossing, isNull);
    });

    test('a flat top scope cannot be left: its trace carries no graphs, so it '
        'takes the one-scope path', () async {
      // The fixture's leaf module alone, as the top: one $not cell (g_leaf),
      // no submodule instance and no parent, so nothing could cross.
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
      final (:container, :service) = rig(
        design: flat,
        selection: const SelectedElement.cell(cellId: 'g_leaf'),
        laidOut: LaidOutGraph(
          graph: const SchematicGraphBuilder().build(flat, scope),
          layout: whole.layout,
        ),
      );
      await container.read(currentLaidOutGraphProvider.future);
      expect(container.read(hierarchyTreeProvider).selected, scope);
      await ConeOfInfluenceController.fromContainer(
        container,
      ).run(ConeOfInfluenceMode.fanin);
      expect(service.last, isNotNull);
      expect(service.last!.crossing, isNull);
    });

    test('on a cone view the trace stays in the cone on show', () async {
      final (:container, :service) = rig(
        laidOut: LaidOutGraph(
          graph: whole.graph,
          layout: whole.layout,
          cone: const ConeViewExtent(
            request: ConeViewRequest(
              scope: top,
              root: SelectedElement.cell(cellId: 'g_out'),
            ),
            scopeCellCount: 3,
          ),
        ),
      );
      await container.read(currentLaidOutGraphProvider.future);
      await ConeOfInfluenceController.fromContainer(
        container,
      ).run(ConeOfInfluenceMode.fanin);
      expect(service.last!.crossing, isNull);
    });

    group('coneViewOffer', () {
      final l10n = lookupL10N(const Locale('en'));
      const leaving = TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: <String>{'g_out', 'u_mid'},
        highlightedEdgeIds: <String>{'e_8_0'},
        highlightedBoundaryPortIds: <String>{},
        leavingPinIds: <String>{'u_mid:y'},
      );

      Future<ConeOfInfluenceController> traced(
        ProviderContainer container,
      ) async {
        await container.read(currentLaidOutGraphProvider.future);
        final controller = ConeOfInfluenceController.fromContainer(container);
        await controller.run(ConeOfInfluenceMode.fanin);
        return controller;
      }

      test('offers Cone View, All Levels when the trace leaves the scope, '
          'and choosing it opens that view on the selection', () async {
        final (:container, service: _) = rig(
          overlay: leaving,
          overrides: <Override>[
            transitiveConeResolverProvider.overrideWithValue(_NoResolver()),
          ],
        );
        final controller = await traced(container);
        expect(controller.leavesScope, isTrue);
        final offer = controller.coneViewOffer(l10n);
        expect(offer?.label, 'Cone View, All Levels');
        offer!.onPressed();
        final shown = container.read(coneViewProvider);
        expect(shown?.isTransitive, isTrue);
        expect(shown?.root, const SelectedElement.cell(cellId: 'g_out'));
        expect(container.read(traceOverlayProvider).isEmpty, isTrue);
      });

      test('offers nothing for a trace that stays in the scope', () async {
        final (:container, service: _) = rig(
          overrides: <Override>[
            transitiveConeResolverProvider.overrideWithValue(_NoResolver()),
          ],
        );
        final controller = await traced(container);
        expect(controller.leavesScope, isFalse);
        expect(controller.coneViewOffer(l10n), isNull);
      });

      test('offers nothing when no walk for every level is bound', () async {
        final (:container, service: _) = rig(overlay: leaving);
        final controller = await traced(container);
        expect(controller.leavesScope, isTrue);
        expect(controller.coneViewOffer(l10n), isNull);
      });
    });
  });
}

/// Returns a fixed overlay and records the request it was asked for.
class _RecordingConeService implements ConeOfInfluenceService {
  _RecordingConeService(this._overlay);
  final TraceOverlay _overlay;
  ConeOfInfluenceRequest? last;

  @override
  TraceOverlay compute(ConeOfInfluenceRequest request) {
    last = request;
    return _overlay;
  }

  @override
  Future<TraceOverlay> computeAsync(ConeOfInfluenceRequest request) async =>
      compute(request);
}

/// A bound walk for every level; never asked to walk here.
class _NoResolver implements TransitiveConeResolver {
  @override
  Future<TraceOverlay> resolve(
    SchematicGraph graph,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  ) => throw UnimplementedError();

  @override
  Future<CrossingCone> resolveCrossing(
    ConeScopeGraphs graphs,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  ) => throw UnimplementedError();
}
