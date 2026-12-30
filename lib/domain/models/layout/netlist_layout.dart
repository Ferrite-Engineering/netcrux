// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';

/// Result of running an ELK layout over one netlist scope. Contains the
/// laid-out [nodes], the routed [edges], and the overall [bounds] of the
/// composition (the bounding box of the root container).
@immutable
class NetlistLayout {
  /// Creates a layout.
  const NetlistLayout({
    required this.nodes,
    required this.edges,
    required this.bounds,
    this.fanoutSummaries = const <FanoutSummary>[],
  });

  /// Parses ELK's root layout output: `{ "id": "root", "x": …, "y": …,
  /// "width": …, "height": …, "children": [...], "edges": [...] }`.
  ///
  /// Tolerant of missing/empty `children` and `edges` keys so callers
  /// don't need to special-case "no graph to lay out".
  factory NetlistLayout.fromJson(Map<String, Object?> json) {
    final bounds = BoundingBox.fromJson(json);
    final children = json['children'] as List<Object?>? ?? const <Object?>[];
    final nodes = <NodePosition>[
      for (final child in children)
        if (child is Map<String, Object?>) NodePosition.fromJson(child),
    ];
    final edgesRaw = json['edges'] as List<Object?>? ?? const <Object?>[];
    final edges = <EdgeRoute>[
      for (final edge in edgesRaw)
        if (edge is Map<String, Object?>) EdgeRoute.fromJson(edge),
    ];
    return NetlistLayout(nodes: nodes, edges: edges, bounds: bounds);
  }

  /// Position and size of each laid-out node.
  final List<NodePosition> nodes;

  /// Routed edges between nodes.
  final List<EdgeRoute> edges;

  /// Overall layout bounds, taken from the root ELK container.
  final BoundingBox bounds;

  /// The summary boxes of the high-fanout nets: each a node of [nodes]
  /// and a route of [edges] under the ids it names, standing for sinks
  /// whose own wires are not routed. Empty when no net has more sinks than
  /// the limit, or the feature is off. Not part of [toJson]: the boxes are
  /// worked out from the layout input, which is cached beside the result.
  final List<FanoutSummary> fanoutSummaries;

  /// The nets with a summary box: their wires are drawn dashed, since some
  /// of their sinks are not drawn with a wire of their own.
  Set<int> get dashedNetIds => _dashedNetIdsCache[this] ??= <int>{
    for (final summary in fanoutSummaries) summary.netId,
  };

  /// The summary box whose node is [id], or `null`.
  FanoutSummary? findFanoutSummary(String id) {
    if (fanoutSummaries.isEmpty) return null;
    final index = _fanoutIndexCache[this] ??= <String, FanoutSummary>{
      for (final summary in fanoutSummaries) ...<String, FanoutSummary>{
        summary.id: summary,
        summary.wireId: summary,
      },
    };
    return index[id];
  }

  /// The summary box whose route is [wireId], or `null`.
  FanoutSummary? findFanoutSummaryOfWire(String wireId) {
    final summary = findFanoutSummary(wireId);
    return summary != null && summary.wireId == wireId ? summary : null;
  }

  /// Looks up a node by id in O(1). Returns `null` when there is no
  /// node with that id.
  ///
  /// Backed by [_nodesById], a lazily-built id→node index. The viewer
  /// resolves elements by id throughout — once per cell and module port
  /// when a scope's scene index is built, and per frame for the selection
  /// and presence overlays — so the former linear scan made those paths
  /// O(n²); the cache makes them O(n).
  NodePosition? findNode(String id) => _nodesById[id];

  /// Looks up an edge by id in O(1). Returns `null` when there is no
  /// edge with that id. Backed by [_edgesById].
  EdgeRoute? findEdge(String id) => _edgesById[id];

  /// Lazily-built id→node index, memoized per instance via [_nodeIndexCache].
  ///
  /// [NetlistLayout] is immutable, so the index is built at most once
  /// per instance and reused for every [findNode]. The cache is an
  /// identity [Expando] rather than a field so the `const` constructor
  /// (and its `const NetlistLayout(...)` call sites) are preserved and
  /// the entry is garbage-collected with the layout. This mirrors the
  /// identity-cache idiom in the Pro `connectivity_projection`.
  ///
  /// On the (malformed) duplicate-id case the first occurrence wins,
  /// matching the previous first-match scan semantics.
  Map<String, NodePosition> get _nodesById =>
      _nodeIndexCache[this] ??= _indexById<NodePosition>(
        nodes,
        (node) => node.id,
      );

  /// Lazily-built id→edge index, memoized per instance via [_edgeIndexCache].
  Map<String, EdgeRoute> get _edgesById =>
      _edgeIndexCache[this] ??= _indexById<EdgeRoute>(
        edges,
        (edge) => edge.id,
      );

  /// Builds an id→item map preserving first-match semantics (the linear
  /// scans this replaces returned the first item with a matching id).
  static Map<String, T> _indexById<T>(
    List<T> items,
    String Function(T) idOf,
  ) {
    final index = <String, T>{};
    for (final item in items) {
      index.putIfAbsent(idOf(item), () => item);
    }
    return index;
  }

  /// Per-instance identity caches for the lazily-built lookup indices.
  /// Keyed by object identity, so equal-but-distinct layouts get their
  /// own index and entries are freed when the layout is collected.
  static final Expando<Map<String, NodePosition>> _nodeIndexCache =
      Expando<Map<String, NodePosition>>('NetlistLayout.nodeIndex');
  static final Expando<Map<String, EdgeRoute>> _edgeIndexCache =
      Expando<Map<String, EdgeRoute>>('NetlistLayout.edgeIndex');
  static final Expando<Set<int>> _dashedNetIdsCache = Expando<Set<int>>(
    'NetlistLayout.dashedNetIds',
  );
  static final Expando<Map<String, FanoutSummary>> _fanoutIndexCache =
      Expando<Map<String, FanoutSummary>>('NetlistLayout.fanoutIndex');

  /// Returns a copy with the given fields replaced.
  NetlistLayout copyWith({
    List<NodePosition>? nodes,
    List<EdgeRoute>? edges,
    BoundingBox? bounds,
    List<FanoutSummary>? fanoutSummaries,
  }) {
    return NetlistLayout(
      nodes: nodes ?? this.nodes,
      edges: edges ?? this.edges,
      bounds: bounds ?? this.bounds,
      fanoutSummaries: fanoutSummaries ?? this.fanoutSummaries,
    );
  }

  /// Serializes to ELK's root shape.
  Map<String, Object?> toJson() => <String, Object?>{
    'id': 'root',
    ...bounds.toJson(),
    'children': <Map<String, Object?>>[
      for (final node in nodes) node.toJson(),
    ],
    'edges': <Map<String, Object?>>[
      for (final edge in edges) edge.toJson(),
    ],
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! NetlistLayout) return false;
    if (other.bounds != bounds) return false;
    if (other.nodes.length != nodes.length) return false;
    for (var i = 0; i < nodes.length; i++) {
      if (other.nodes[i] != nodes[i]) return false;
    }
    if (other.edges.length != edges.length) return false;
    for (var i = 0; i < edges.length; i++) {
      if (other.edges[i] != edges[i]) return false;
    }
    if (other.fanoutSummaries.length != fanoutSummaries.length) return false;
    for (var i = 0; i < fanoutSummaries.length; i++) {
      if (other.fanoutSummaries[i] != fanoutSummaries[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    bounds,
    Object.hashAll(nodes),
    Object.hashAll(edges),
    Object.hashAll(fanoutSummaries),
  );

  @override
  String toString() =>
      'NetlistLayout(nodes: ${nodes.length}, edges: ${edges.length}, bounds: $bounds)';
}
