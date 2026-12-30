// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';

/// The schematic graphs of the scopes a crossing cone walks, built the first
/// time the walk enters each one.
///
/// [scope] is the cone's own scope, whose [scopeGraph] the canvas has already
/// built; every other scope's graph comes from [build] (in the app,
/// `SchematicGraphBuilder.build`), once.
class ConeScopeGraphs {
  /// Creates the graphs of a cone cut from [scope] of [model].
  ConeScopeGraphs({
    required this.model,
    required this.scope,
    required SchematicGraph scopeGraph,
    required this.build,
  }) {
    _graphs[scope] = scopeGraph;
  }

  /// The design.
  final NetlistModel model;

  /// The cone's own scope.
  final HierarchyNode scope;

  /// Builds the schematic graph of a scope the walk enters.
  final SchematicGraph Function(HierarchyNode node) build;
  final Map<HierarchyNode, SchematicGraph> _graphs =
      <HierarchyNode, SchematicGraph>{};
  final Map<HierarchyNode, Map<String, List<String>>> _pins =
      <HierarchyNode, Map<String, List<String>>>{};
  final Map<HierarchyNode, Map<String, List<int>>> _bySink =
      <HierarchyNode, Map<String, List<int>>>{};
  final Map<HierarchyNode, Map<String, List<int>>> _byDriver =
      <HierarchyNode, Map<String, List<int>>>{};
  final Map<(HierarchyNode, String), HierarchyNode?> _children =
      <(HierarchyNode, String), HierarchyNode?>{};
  final Map<HierarchyNode, HierarchyNode?> _parents =
      <HierarchyNode, HierarchyNode?>{};

  /// The schematic graph of [node].
  SchematicGraph graphOf(HierarchyNode node) => _graphs[node] ??= build(node);

  /// The pin ids of each cell of [node]'s graph, by cell id (the first cell
  /// of an id owns it, as everywhere else an id is looked up).
  Map<String, List<String>> pinsOf(HierarchyNode node) => _pins[node] ??= () {
    final byCell = <String, List<String>>{};
    for (final cell in graphOf(node).cells) {
      byCell.putIfAbsent(
        cell.id,
        () => <String>[for (final port in cell.ports) port.id],
      );
    }
    return byCell;
  }();

  /// The wires of [node]'s graph that end at each pin, as indices into its
  /// `edges` in ascending order: by the wire's sink when [sink] is true (a
  /// fan-in step), by its driver otherwise (a fan-out step). Built once per
  /// scope and direction, so a walk with no depth limit costs the wires it
  /// crosses, not every wire of the scope on every level.
  Map<String, List<int>> edgesAt(HierarchyNode node, {required bool sink}) {
    final cache = sink ? _bySink : _byDriver;
    return cache[node] ??= () {
      final byPin = <String, List<int>>{};
      final edges = graphOf(node).edges;
      for (var i = 0; i < edges.length; i++) {
        final edge = edges[i];
        final pin = sink ? edge.targetPortId : edge.sourcePortId;
        byPin.putIfAbsent(pin, () => <int>[]).add(i);
      }
      return byPin;
    }();
  }

  /// The scope inside the submodule instance [cellId] of [node], or null
  /// when the cell is a primitive, a cell-library cell or a black box.
  HierarchyNode? childOf(HierarchyNode node, String cellId) =>
      _children.putIfAbsent((node, cellId), () => node.child(model, cellId));

  /// The scope [node] is instantiated in, or null for the top module.
  HierarchyNode? parentOf(HierarchyNode node) =>
      _parents.putIfAbsent(node, () => node.parent(model));

  /// Whether a cone cut from [scope] can leave it at all: [scope] has a
  /// parent, or holds a submodule instance ([childOf] not null for one of its
  /// cells). A flat top module cannot, so a walk there never needs these
  /// graphs. Looks at the module's cells alone: builds no graph and no index.
  bool get canLeaveScope {
    if (parentOf(scope) != null) return true;
    final module = model.modules[scope.moduleName];
    if (module == null) return false;
    for (final cell in module.cells.values) {
      final child = model.modules[cell.type];
      if (child != null && !child.isBlackBox) return true;
    }
    return false;
  }
}

/// What a crossing cone holds in one scope, by the ids that scope's
/// [SchematicGraph] gives them.
@immutable
class ConeScopeMembers {
  /// Creates one scope's members.
  const ConeScopeMembers({
    this.cells = const <String>{},
    this.edges = const <String>{},
    this.boundaryPorts = const <String>{},
    this.frames = const <String>{},
  });

  /// The leaf cells (primitives, cell-library cells, black boxes) reached.
  final Set<String> cells;

  /// The wires the walk crossed.
  final Set<String> edges;

  /// The scope's own boundary ports (`port:<name>`) the cone reaches. For the
  /// outermost scope drawn these are boundary ports; for every other scope
  /// they are the pins on the edge of its frame.
  final Set<String> boundaryPorts;

  /// The submodule instances of this scope the cone enters, by cell id: each
  /// is drawn as a frame, never as a cell.
  final Set<String> frames;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConeScopeMembers &&
          _setEquals(other.cells, cells) &&
          _setEquals(other.edges, edges) &&
          _setEquals(other.boundaryPorts, boundaryPorts) &&
          _setEquals(other.frames, frames));

  @override
  int get hashCode => Object.hash(
    cells.length,
    edges.length,
    boundaryPorts.length,
    frames.length,
  );

  @override
  String toString() =>
      'ConeScopeMembers(cells: $cells, edges: $edges, '
      'boundaryPorts: $boundaryPorts, frames: $frames)';
}

bool _setEquals(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// A cone that may span several scopes: the members it holds in each scope
/// it entered, keyed by scope, the cone's own [scope] first and every other
/// scope in the order the walk first entered it.
@immutable
class CrossingCone {
  /// Creates a cone.
  const CrossingCone({required this.scope, required this.scopes});

  /// The scope the cone was cut from.
  final HierarchyNode scope;

  /// The members in each scope the cone entered.
  final Map<HierarchyNode, ConeScopeMembers> scopes;

  /// Whether the cone left [scope]: it entered a submodule or climbed into
  /// the parent. A cone that did not is exactly the cone the walk in one
  /// scope gives (`coneViewMembership`), and is laid out as one.
  bool get crossesScopes => scopes.length > 1;

  /// The outermost scope the cone reached: [scope] or one of its ancestors.
  /// Every scope the cone entered lies inside it.
  HierarchyNode get outermost {
    var best = scope;
    for (final node in scopes.keys) {
      if (node.depth < best.depth) best = node;
    }
    return best;
  }

  /// The members in [node], or none.
  ConeScopeMembers membersOf(HierarchyNode node) =>
      scopes[node] ?? const ConeScopeMembers();

  /// The members in [scope] as a [TraceOverlay] in [mode]: what the canvas
  /// lays out when the cone did not cross ([crossesScopes] false).
  TraceOverlay overlayOfScope(TraceOverlayMode mode) {
    final own = membersOf(scope);
    return TraceOverlay(
      mode: mode,
      highlightedCellIds: Set<String>.unmodifiable(own.cells),
      highlightedEdgeIds: Set<String>.unmodifiable(own.edges),
      highlightedBoundaryPortIds: Set<String>.unmodifiable(own.boundaryPorts),
    );
  }

  /// The pins of [scope] through which the cone passes between [scope] and
  /// another module, by the ids [scope]'s graph gives them: each pin of a
  /// submodule instance it goes into or comes back out of
  /// (`<instance>:<port>`, one per port of the child scope the cone reached),
  /// and, when [scope] is not the top module ([graphs] knows its parent),
  /// each of [scope]'s own ports the cone reached, through which it carries
  /// on in the parent. Empty for a cone that never left [scope].
  ///
  /// What a trace drawn on [scope]'s whole layout marks: the cells it lights
  /// are [scope]'s, and these pins say where it carries on.
  Set<String> leavingPinsOf(ConeScopeGraphs graphs) {
    if (!crossesScopes) return const <String>{};
    final own = membersOf(scope);
    final pins = <String>{};
    for (final instance in own.frames) {
      final child = graphs.childOf(scope, instance);
      if (child == null) continue;
      for (final port in membersOf(child).boundaryPorts) {
        pins.add('$instance:${port.substring('port:'.length)}');
      }
    }
    if (graphs.parentOf(scope) != null) pins.addAll(own.boundaryPorts);
    return Set<String>.unmodifiable(pins);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! CrossingCone || other.scope != scope) return false;
    if (other.scopes.length != scopes.length) return false;
    for (final entry in scopes.entries) {
      if (other.scopes[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(scope, scopes.length);

  @override
  String toString() => 'CrossingCone(${scope.path}, $scopes)';
}
