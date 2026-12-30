// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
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

  /// The scope inside the submodule instance [cellId] of [node], or null
  /// when the cell is a primitive, a cell-library cell or a black box.
  HierarchyNode? childOf(HierarchyNode node, String cellId) =>
      _children.putIfAbsent((node, cellId), () => node.child(model, cellId));

  /// The scope [node] is instantiated in, or null for the top module.
  HierarchyNode? parentOf(HierarchyNode node) =>
      _parents.putIfAbsent(node, () => node.parent(model));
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

/// The cone of [root] in [graphs]' scope, walked [mode] for [depth] levels,
/// following the signal through module boundaries.
///
/// Each level is the one-step trace of `coneMembership`, per scope: every wire
/// whose near end (fan-in: its sink; fan-out: its driver) is on the frontier
/// is a member, and its far end is reached. A leaf cell reached at one pin is
/// a member and its other pins are the next level's frontier. Two kinds of pin
/// cross a boundary instead, in the same level, so a boundary costs no level:
///
/// * a pin `u:n` of a submodule instance continues from the child scope's
///   boundary port `port:n`, and the instance is a frame, never a cell;
/// * a boundary port `port:n` of a scope other than the top continues from
///   the instance's pin `i:n` in the parent scope.
///
/// The seeds are the pins [root] names (every pin of a cell, the pin, both
/// ends of a wire, the boundary port), each treated as a pin just reached, so
/// a seed on a submodule instance also continues inside it and a seed on a
/// boundary port also continues in the parent. A (scope, pin) pair is
/// visited once. [depth] below one walks nothing; the cone then holds
/// [root]'s own anchor.
///
/// Within a level each scope's wires are taken in its graph's order, and the
/// scopes in the order the walk entered them, so the result does not depend
/// on set iteration order.
CrossingCone crossingConeMembership(
  ConeScopeGraphs graphs,
  SelectedElement root, {
  required ConeOfInfluenceMode mode,
  required int depth,
}) => _CrossingWalk(
  graphs,
  fanIn: mode == ConeOfInfluenceMode.fanin,
).run(root, depth);

/// The crossing cone of [root] for a cone view walked [direction] for
/// [depth] levels: [crossingConeMembership] fan-in, or the union of the
/// fan-in and fan-out cones.
CrossingCone crossingConeViewMembership(
  ConeScopeGraphs graphs,
  SelectedElement root, {
  required ConeViewDirection direction,
  required int depth,
}) {
  final fanIn = crossingConeMembership(
    graphs,
    root,
    mode: ConeOfInfluenceMode.fanin,
    depth: depth,
  );
  if (direction == ConeViewDirection.fanIn) return fanIn;
  return unionCrossingCones(
    fanIn,
    crossingConeMembership(
      graphs,
      root,
      mode: ConeOfInfluenceMode.fanout,
      depth: depth,
    ),
  );
}

/// The members of both [a] and [b], in [a]'s scope order then [b]'s.
CrossingCone unionCrossingCones(CrossingCone a, CrossingCone b) {
  final scopes = <HierarchyNode, _MutableMembers>{};
  for (final cone in <CrossingCone>[a, b]) {
    for (final entry in cone.scopes.entries) {
      scopes.putIfAbsent(entry.key, _MutableMembers.new).addAll(entry.value);
    }
  }
  return CrossingCone(
    scope: a.scope,
    scopes: Map<HierarchyNode, ConeScopeMembers>.unmodifiable(
      scopes.map((node, members) => MapEntry(node, members.freeze())),
    ),
  );
}

class _MutableMembers {
  final Set<String> cells = <String>{};
  final Set<String> edges = <String>{};
  final Set<String> boundaryPorts = <String>{};
  final Set<String> frames = <String>{};

  void addAll(ConeScopeMembers other) {
    cells.addAll(other.cells);
    edges.addAll(other.edges);
    boundaryPorts.addAll(other.boundaryPorts);
    frames.addAll(other.frames);
  }

  ConeScopeMembers freeze() => ConeScopeMembers(
    cells: Set<String>.unmodifiable(cells),
    edges: Set<String>.unmodifiable(edges),
    boundaryPorts: Set<String>.unmodifiable(boundaryPorts),
    frames: Set<String>.unmodifiable(frames),
  );
}

class _CrossingWalk {
  _CrossingWalk(this.graphs, {required this.fanIn});

  final ConeScopeGraphs graphs;
  final bool fanIn;

  final Map<HierarchyNode, _MutableMembers> _members =
      <HierarchyNode, _MutableMembers>{};
  final Set<(HierarchyNode, String)> _visited = <(HierarchyNode, String)>{};

  _MutableMembers _of(HierarchyNode node) =>
      _members.putIfAbsent(node, _MutableMembers.new);

  CrossingCone run(SelectedElement root, int depth) {
    final scope = graphs.scope;
    _of(scope);
    _addAnchor(scope, root);

    // The frontier of the level being walked, per scope, in the order the
    // scopes were entered; a crossing adds to it while the level runs.
    var frontier = <HierarchyNode, Set<String>>{};

    if (depth >= 1) {
      for (final pin in _seedPins(scope, root)) {
        _enter(frontier, scope, pin);
      }
    }
    for (var level = 0; level < depth && frontier.isNotEmpty; level++) {
      final next = <HierarchyNode, Set<String>>{};
      // The pins already walked from in this level, per scope, so a crossing
      // into a scope already walked in it walks only the pins it added.
      final done = <HierarchyNode, Set<String>>{};
      while (true) {
        final pending = <HierarchyNode, Set<String>>{};
        for (final entry in frontier.entries) {
          final fresh = entry.value.difference(
            done[entry.key] ?? const <String>{},
          );
          if (fresh.isNotEmpty) pending[entry.key] = fresh;
        }
        if (pending.isEmpty) break;
        for (final entry in pending.entries) {
          done.putIfAbsent(entry.key, () => <String>{}).addAll(entry.value);
          _walkScope(entry.key, entry.value, frontier, next);
        }
      }
      frontier = next;
    }

    final ordered = <HierarchyNode, ConeScopeMembers>{
      scope: _members[scope]!.freeze(),
      for (final entry in _members.entries)
        if (entry.key != scope) entry.key: entry.value.freeze(),
    };
    return CrossingCone(
      scope: scope,
      scopes: Map<HierarchyNode, ConeScopeMembers>.unmodifiable(ordered),
    );
  }

  /// Puts [pin] of [node] on the frontier [into], unless visited, and
  /// carries it across the boundary it sits on, if any ([_reach]).
  void _enter(
    Map<HierarchyNode, Set<String>> into,
    HierarchyNode node,
    String pin,
  ) {
    if (!_visited.add((node, pin))) return;
    into.putIfAbsent(node, () => <String>{}).add(pin);
    _cross(node, pin, (other, otherPin) => _enter(into, other, otherPin));
  }

  /// Marks [pin] of [node] reached, unless visited, and puts the pin on the
  /// other side of its boundary on the frontier [into]. The pin itself is
  /// not walked from in [node]: as in the walk in one scope, a far end that
  /// is a boundary port ends the walk in that scope.
  void _reach(
    Map<HierarchyNode, Set<String>> into,
    HierarchyNode node,
    String pin,
  ) {
    if (!_visited.add((node, pin))) return;
    _cross(node, pin, (other, otherPin) => _enter(into, other, otherPin));
  }

  /// One level's step in [node] from its frontier pins [near].
  void _walkScope(
    HierarchyNode node,
    Set<String> near,
    Map<HierarchyNode, Set<String>> frontier,
    Map<HierarchyNode, Set<String>> next,
  ) {
    final members = _of(node);
    final pinsByCell = graphs.pinsOf(node);
    for (final edge in graphs.graphOf(node).edges) {
      final nearPin = fanIn ? edge.targetPortId : edge.sourcePortId;
      if (!near.contains(nearPin)) continue;
      members.edges.add(edge.id);
      final far = fanIn ? edge.sourcePortId : edge.targetPortId;
      if (far.startsWith('port:')) {
        members.boundaryPorts.add(far);
        // Up into the parent, in this level.
        _reach(frontier, node, far);
        continue;
      }
      final cellId = cellIdOfPinId(far);
      if (cellId == null) continue;
      if (graphs.childOf(node, cellId) != null) {
        // Down into the submodule, in this level.
        _reach(frontier, node, far);
        continue;
      }
      members.cells.add(cellId);
      if (!_visited.add((node, far))) continue;
      for (final other in pinsByCell[cellId] ?? const <String>[]) {
        _enter(next, node, other);
      }
    }
  }

  /// The pin on the other side of the boundary [pin] of [node] sits on, if
  /// any, handed to [onto]: a submodule instance's pin continues at the
  /// child's boundary port, a boundary port at the parent's instance pin.
  /// Records the frame and its pin on both sides.
  void _cross(
    HierarchyNode node,
    String pin,
    void Function(HierarchyNode node, String pin) onto,
  ) {
    if (pin.startsWith('port:')) {
      _of(node).boundaryPorts.add(pin);
      final parent = graphs.parentOf(node);
      if (parent == null) return;
      final instance = node.path.last;
      _of(parent).frames.add(instance);
      onto(parent, '$instance:${pin.substring(5)}');
      return;
    }
    final cellId = cellIdOfPinId(pin);
    if (cellId == null) return;
    final child = graphs.childOf(node, cellId);
    if (child == null) return;
    _of(node).frames.add(cellId);
    final port = 'port:${pin.substring(cellId.length + 1)}';
    _of(child).boundaryPorts.add(port);
    onto(child, port);
  }

  /// Adds [root]'s own anchor in [node]: a leaf cell, a frame (a submodule
  /// instance, or a pin of one), a boundary port, or a wire with the
  /// anchors of both its ends.
  void _addAnchor(HierarchyNode node, SelectedElement root) {
    final members = _of(node);
    void addCell(String cellId) {
      if (graphs.childOf(node, cellId) != null) {
        members.frames.add(cellId);
      } else {
        members.cells.add(cellId);
      }
    }

    void addHost(String pinId) {
      if (pinId.startsWith('port:')) {
        members.boundaryPorts.add(pinId);
        return;
      }
      final cellId = cellIdOfPinId(pinId);
      if (cellId != null) addCell(cellId);
    }

    switch (root) {
      case SelectedElementNone():
        break;
      case SelectedElementCell(:final cellId):
        addCell(cellId);
      case SelectedElementPort(:final cellId):
        addCell(cellId);
      case SelectedElementBoundaryPort(:final portId):
        members.boundaryPorts.add(portId);
      case SelectedElementWire(:final edgeId):
        members.edges.add(edgeId);
        for (final edge in graphs.graphOf(node).edges) {
          if (edge.id != edgeId) continue;
          addHost(edge.sourcePortId);
          addHost(edge.targetPortId);
        }
    }
  }

  /// The pins the walk from [root] starts at, as `coneMembership` seeds.
  List<String> _seedPins(HierarchyNode node, SelectedElement root) {
    final graph = graphs.graphOf(node);
    switch (root) {
      case SelectedElementNone():
        return const <String>[];
      case SelectedElementCell(:final cellId):
        return <String>{
          for (final cell in graph.cells)
            if (cell.id == cellId)
              for (final port in cell.ports) port.id,
        }.toList();
      case SelectedElementPort(:final portId):
        return <String>[portId];
      case SelectedElementBoundaryPort(:final portId):
        return <String>[portId];
      case SelectedElementWire(:final edgeId):
        return <String>{
          for (final edge in graph.edges)
            if (edge.id == edgeId) ...<String>[
              edge.sourcePortId,
              edge.targetPortId,
            ],
        }.toList();
    }
  }
}
