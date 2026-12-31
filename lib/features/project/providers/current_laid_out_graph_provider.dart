// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/interfaces/transitive_cone_resolver.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/liberty_cell_providers.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/project/providers/scope_layout_gate_provider.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/statistics/providers/layout_timing_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/features/viewer/services/schematic_scene_index.dart';
import 'package:netcrux/services/custom_cell_symbols/cell_symbol_geometry_provider.dart';
import 'package:netcrux/services/layout/elk_cone_input.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/layout/fanout_summary_plan.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/cone_drawing.dart';
import 'package:netcrux/services/schematic/cone_membership.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';
import 'package:netcrux/services/schematic/transitive_cone_resolver_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'current_laid_out_graph_provider.g.dart';

/// Streams the [LaidOutGraph] for the currently selected scope.
///
/// Composition:
///   1. `loadedNetlistProvider` → NetlistModel?
///   2. `hierarchyTreeProvider.selected` → HierarchyNode?
///   3. SchematicGraphBuilder → SchematicGraph, through
///      `ElkLayoutService.schematicScope`, in steps between frames for a
///      large scope (skipped, with an empty result, for a scope above the
///      layout limit: `scopeLayoutGateProvider`)
///   4. ElkLayoutService → NetlistLayout
///   5. Pair (3) + (4) → LaidOutGraph
///
/// Yields `LaidOutGraph.empty` until both a model and a selection
/// are available so the canvas has something to paint immediately
/// — no flicker between "still loading" and "first paint".
///
/// No automatic retry ([noElaborationRetry]): this provider fails only by
/// re-throwing a deterministic upstream elaboration error or a
/// deterministic layout failure, so Riverpod's backoff retry would just
/// re-run ELK against the same input while churning listeners.
@Riverpod(keepAlive: true, retry: noElaborationRetry)
Future<LaidOutGraph> currentLaidOutGraph(Ref ref) async {
  final modelAsync = ref.watch(loadedNetlistProvider);
  // Elaboration failed (e.g. yosys missing, source files absent, parse
  // error) — propagate so the schematic canvas surfaces the error via
  // its error view instead of silently painting an empty graph.
  if (modelAsync.hasError) {
    Error.throwWithStackTrace(
      modelAsync.error!,
      modelAsync.stackTrace ?? StackTrace.current,
    );
  }
  // The selected scope only. The tree's state also holds the filter text and
  // which rows are expanded, and neither changes what is drawn: watching it
  // whole laid the scope out again on every letter typed into the filter,
  // and on a scope that takes longer than a frame the canvas was replaced by
  // the progress view and remounted, taking focus from the filter field
  // (netcrux#80).
  final node = ref.watch(hierarchyTreeProvider.select((tree) => tree.selected));
  // No model loaded yet, or no scope selected — nothing to lay out.
  if (modelAsync.value == null || node == null) {
    return LaidOutGraph.empty;
  }
  final model = modelAsync.value!;
  final module = node.resolve(model);
  if (module == null) return LaidOutGraph.empty;

  // A scope with more cells than the layout limit waits for the user: the
  // canvas says so and offers a cone view. Nothing for the whole scope is
  // built, neither the schematic graph nor the layout input, so opening,
  // entering or restoring a scope of millions of cells stays instant.
  if (ref.watch(scopeLayoutGateProvider).deferred) return LaidOutGraph.empty;

  // Custom cell symbols shape the cells they draw, so a symbol added,
  // removed or re-anchored lays the scope out again. Open core always has
  // none, and the provider is value-equal, so this never re-solves there.
  final symbols = ref.watch(cellSymbolGeometriesProvider);

  // The cell libraries decide how their cells are drawn and where their
  // supply pins sit. Awaited before anything is built, so a gate-level scope
  // is laid out once, with its gate symbols, rather than first as boxes.
  final liberty = await ref.watch(libertyCellSymbolsProvider.future);

  // The high-fanout limit and grouping (Settings, Engines): a change lays
  // the scope out again, since the nets above the limit get a new input.
  // Until the settings are read, the defaults.
  final fanout = ref.watch(
    appSettingsProvider.select(
      (settings) =>
          settings.value?.fanoutSummaryOptions ?? const FanoutSummaryOptions(),
    ),
  );

  final service = ref.read(elkLayoutServiceProvider);
  // Leaving this scope (a new selection rebuilds the provider), entering or
  // leaving a cone view, or closing the tab abandons a schematic build or a
  // solve still running for it. The native engine stops at its next check
  // and its worker stays warm; on web the Web Worker is terminated.
  // Without this a slow scope kept a core busy after the user had moved on,
  // and the next layout queued behind it. The progress view's Cancel takes
  // the same path.
  ref.onDispose(service.cancelInFlightLayout);

  // The scope's schematic, and the module the layout lays out, built in
  // steps between frames for a large scope. On a 100,000-cell scope the
  // build is a few hundred milliseconds, and done in one piece it froze the
  // window right after Lay out anyway (netcrux#97).
  final schematic = await service.schematicScope(
    model,
    module,
    liberty: liberty,
  );
  final graph = schematic.graph;
  if (graph.isEmpty) return LaidOutGraph.empty;

  // A cone view of this scope lays out the cone instead of the scope. The
  // cone is resolved on the graph above, before any layout, so a scope too
  // large to lay out quickly never has to be laid out to show one. Entering
  // or leaving a cone view rebuilds this provider, which abandons a solve
  // still running for the other one (below).
  final cone = ref.watch(coneViewProvider);
  final coneHere = cone != null && cone.scope == node ? cone : null;
  final coneDepth = coneHere?.depth;
  // The cone with no depth limit is the Pro form: walked by the resolver
  // the Pro overlay binds for a licence that admits it. With none bound the
  // scope is shown whole.
  final transitive = coneHere != null && coneDepth == null
      ? ref.watch(transitiveConeResolverProvider)
      : null;

  TraceOverlay? members;
  ConeDrawing? drawing;
  var crossingFellBack = false;
  if (coneHere != null && coneDepth != null) {
    // Unless the user chose Stay in this scope, the cone follows the signal
    // through module ports (netcrux#104). A cone that never left the scope,
    // or one whose drawn ids would collide, is the walk in one scope, laid
    // out exactly as before; the second is recorded on the extent, so the
    // bar shows Stay in this scope on rather than claim a crossing.
    if (!coneHere.stayInScope) {
      final graphs = coneScopeGraphsOf(model, node, graph, liberty);
      final crossing = _drawCrossing(
        crossingConeViewMembership(
          graphs,
          coneHere.root,
          direction: coneHere.direction,
          depth: coneDepth,
        ),
        graphs,
        model,
        liberty,
      );
      drawing = crossing.drawing;
      crossingFellBack = crossing.fellBack;
    }
    if (drawing == null) {
      members = coneViewMembership(
        graph,
        coneHere.root,
        direction: coneHere.direction,
        depth: coneDepth,
      );
    }
  } else if (coneHere != null && transitive != null) {
    // All levels: the Pro resolver walks the whole cone, across module
    // boundaries unless the user chose Stay in this scope, and the crossing
    // cone is drawn as the depth-limited one is. A cone that never left the
    // scope, or one that cannot be drawn across scopes, is the resolver's
    // walk in one scope, laid out exactly as before.
    if (!coneHere.stayInScope) {
      final graphs = coneScopeGraphsOf(model, node, graph, liberty);
      final crossing = _drawCrossing(
        await _transitiveCrossing(transitive, graphs, coneHere),
        graphs,
        model,
        liberty,
      );
      drawing = crossing.drawing;
      crossingFellBack = crossing.fellBack;
    }
    if (drawing == null) {
      members = await _transitiveMembers(transitive, graph, coneHere);
    }
  }
  // Time the pass for the statistics strip. Layout is the
  // slowest non-elaboration step in the pipeline, and on a large scope
  // "is it hung or is it working?" is a real question.
  //
  // Only the *completed* duration is published, and only after the await:
  // Riverpod forbids a provider mutating another during its build, and
  // "a pass is in flight" is already exactly this provider's own
  // `AsyncValue.isLoading` — a second flag could only ever disagree.
  final stopwatch = Stopwatch()..start();
  try {
    if (drawing != null && coneHere != null) {
      // Each scope's nets above the high-fanout limit draw their first
      // sinks and summary boxes in the scope's frame, as in a cone of one
      // scope; the boxes are placed once the engine has placed the stacks.
      final parts = buildElkConeLayoutParts(
        drawing.scopes,
        symbols: symbols,
        liberty: liberty,
        fanout: fanout,
      );
      final layout = await service.layoutCone(
        parts.input,
        (resultJson) =>
            expandFanoutStacks(parseElkConeLayout(resultJson), parts.fanouts),
      );
      ref.read(layoutTimingProvider.notifier).completed(stopwatch.elapsed);
      final laidOut = LaidOutGraph(
        graph: drawing.graph,
        layout: layout,
        symbolCells: <String, Set<String>>{
          for (final scope in drawing.scopes)
            for (final entry in symbolCellAnchoredPorts(
              scope.module,
              symbols,
            ).entries)
              if (scope.only.cellIds.contains(entry.key) &&
                  !scope.frameInstances.contains(entry.key))
                '${scope.cellPrefix}${entry.key}': entry.value,
        },
        cone: ConeViewExtent(
          request: coneHere,
          scopeCellCount: graph.cells.length,
          frames: drawing.frames,
          origins: drawing.origins,
        ),
      );
      await SchematicSceneIndex.warm(laidOut);
      return laidOut;
    }
    // The same module the graph builder draws from, so every pin it adds
    // for a declared-but-unconnected port has a place, and the cells it
    // hides take no room.
    final patched = schematic.module;
    final shown = members == null ? graph : coneSubgraph(graph, members);
    final layout = await service.layout(
      patched,
      symbols: symbols,
      liberty: liberty,
      fanout: fanout,
      only: members == null
          ? null
          : ElkSubgraph(
              cellIds: <String>{for (final c in shown.cells) c.id},
              boundaryPortIds: <String>{
                for (final b in shown.boundaryPorts) b.id,
              },
              edgeIds: <String>{for (final e in shown.edges) e.id},
            ),
    );
    ref.read(layoutTimingProvider.notifier).completed(stopwatch.elapsed);
    final symbolCells = symbolCellAnchoredPorts(patched, symbols);
    final laidOut = LaidOutGraph(
      graph: shown,
      layout: layout,
      symbolCells: members == null
          ? symbolCells
          : <String, Set<String>>{
              for (final entry in symbolCells.entries)
                if (members.highlightedCellIds.contains(entry.key))
                  entry.key: entry.value,
            },
      cone: coneHere == null || members == null
          ? null
          : ConeViewExtent(
              request: coneHere,
              scopeCellCount: graph.cells.length,
              crossingFellBack: crossingFellBack,
            ),
    );
    // The scene index the painter, the hit-tester and the keyboard
    // navigator read is built here, before the graph reaches the canvas, and
    // on another isolate for a large scope. Built on first use instead, a
    // 100,000-cell scope spent its first frame and its first click building
    // grids on the UI thread.
    await SchematicSceneIndex.warm(laidOut);
    return laidOut;
  } on LayoutException {
    // Deliberately not recorded: a failed layout measures how long the
    // failure took to detect, not what laying this scope out costs, and
    // it would spike the sparkline with a meaningless number.
    //
    // Layout failures are surfaced as an empty canvas with the
    // exception bubbling through `AsyncValue.error`. The Diagnostics
    // panel shows the underlying cause.
    rethrow;
  }
}

/// The graphs a cone or a trace walks across module boundaries from [scope]
/// of [model], whose schematic is [graph]: every other scope's schematic is
/// built, with the same cell libraries, only when the walk enters it, so a
/// scope held back for its size never has a neighbour laid out whole.
ConeScopeGraphs coneScopeGraphsOf(
  NetlistModel model,
  HierarchyNode scope,
  SchematicGraph graph,
  LibertyCellSymbols liberty,
) {
  final builder = SchematicGraphBuilder(liberty: liberty);
  return ConeScopeGraphs(
    model: model,
    scope: scope,
    scopeGraph: graph,
    build: (node) => builder.build(model, node),
  );
}

/// The drawing of [cone], walked across module boundaries over [graphs].
/// The drawing is null when the cone never left the scope, or when it left
/// but cannot be drawn across scopes ([coneDrawing]; then [fellBack] is
/// true): the cone is then the walk in one scope.
({ConeDrawing? drawing, bool fellBack}) _drawCrossing(
  CrossingCone cone,
  ConeScopeGraphs graphs,
  NetlistModel model,
  LibertyCellSymbols liberty,
) {
  if (!cone.crossesScopes) return (drawing: null, fellBack: false);
  final drawing = coneDrawing(
    cone,
    graphs,
    moduleOf: (node) {
      final module = node.resolve(model);
      return module == null
          ? null
          : schematicScopeModule(model, module, liberty: liberty);
    },
  );
  return (drawing: drawing, fellBack: drawing == null);
}

/// The whole cone of [request] across module boundaries, walked by
/// [resolver] over [graphs] fan-in, or fan-in and fan-out together.
Future<CrossingCone> _transitiveCrossing(
  TransitiveConeResolver resolver,
  ConeScopeGraphs graphs,
  ConeViewRequest request,
) async {
  final fanIn = await resolver.resolveCrossing(
    graphs,
    request.root,
    ConeOfInfluenceMode.fanin,
  );
  if (request.direction == ConeViewDirection.fanIn) return fanIn;
  return unionCrossingCones(
    fanIn,
    await resolver.resolveCrossing(
      graphs,
      request.root,
      ConeOfInfluenceMode.fanout,
    ),
  );
}

/// The whole cone of [request] in [graph], walked by [resolver] fan-in, or
/// fan-in and fan-out together, with the root's own anchor added so a root
/// with no connectivity is drawn alone rather than not at all.
Future<TraceOverlay> _transitiveMembers(
  TransitiveConeResolver resolver,
  SchematicGraph graph,
  ConeViewRequest request,
) async {
  var members = await resolver.resolve(
    graph,
    request.root,
    ConeOfInfluenceMode.fanin,
  );
  if (request.direction == ConeViewDirection.fanInAndFanOut) {
    members = unionConeMembership(
      members,
      await resolver.resolve(graph, request.root, ConeOfInfluenceMode.fanout),
    );
  }
  final cells = <String>{...members.highlightedCellIds};
  final boundaries = <String>{...members.highlightedBoundaryPortIds};
  final edges = <String>{...members.highlightedEdgeIds};
  addConeAnchors(graph, request.root, cells, boundaries, edges);
  return TraceOverlay(
    mode: members.mode ?? TraceOverlayMode.fanin,
    highlightedCellIds: cells,
    highlightedEdgeIds: edges,
    highlightedBoundaryPortIds: boundaries,
  );
}
