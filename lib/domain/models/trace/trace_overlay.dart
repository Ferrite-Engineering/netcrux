// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';

/// Direction of a one-step trace overlay.
enum TraceOverlayMode {
  /// Fanin: highlight drivers of the selected element.
  fanin,

  /// Fanout: highlight loads of the selected element.
  fanout,
}

/// Which command drew a trace: the legend names it, and the narrower clear
/// commands (Clear Cone of Influence, Clear X-Trace) remove only their own.
enum TraceSource {
  /// Show Fan-in / Show Fan-out: one step from the root.
  fanTrace,

  /// Show Cone of Influence: the transitive cone.
  coneOfInfluence,

  /// Show X-Trace: the back cone of an unknown value.
  xTrace,
}

/// One of several traces shown at once: what it started from, which command
/// drew it, the palette slot its colour comes from, and what it reaches.
///
/// The colour itself is not stored: [colorSlot] indexes the trace palette of
/// the theme on show (`trace_palette.dart`), so a theme change recolours every
/// trace without touching the overlay.
@immutable
class TraceLayer {
  /// A trace from [root] (named [rootLabel] in the legend), drawn by
  /// [source] in direction [mode], coloured by [colorSlot], reaching
  /// [members].
  const TraceLayer({
    required this.root,
    required this.rootLabel,
    required this.source,
    required this.mode,
    required this.colorSlot,
    required this.members,
  });

  /// The element the trace started from.
  final SelectedElement root;

  /// The root's name as the legend writes it.
  final String rootLabel;

  /// The command that drew the trace.
  final TraceSource source;

  /// The trace's direction.
  final TraceOverlayMode mode;

  /// The trace palette slot: unique among the traces on show, the lowest
  /// slot free when the trace was added.
  final int colorSlot;

  /// The cells, wires and module ports the trace reaches, with no layers of
  /// its own.
  final TraceOverlay members;

  /// Whether this trace and [other] are the same trace: the same root, drawn
  /// by the same command in the same direction. Adding a trace that is the
  /// same as one on show replaces it in place.
  bool isSameTraceAs(TraceLayer other) =>
      other.root == root && other.source == source && other.mode == mode;

  /// This trace with [members] and the slot [colorSlot] in place of its own.
  TraceLayer copyWith({TraceOverlay? members, int? colorSlot}) => TraceLayer(
    root: root,
    rootLabel: rootLabel,
    source: source,
    mode: mode,
    colorSlot: colorSlot ?? this.colorSlot,
    members: members ?? this.members,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TraceLayer &&
          other.root == root &&
          other.rootLabel == rootLabel &&
          other.source == source &&
          other.mode == mode &&
          other.colorSlot == colorSlot &&
          other.members == members);

  @override
  int get hashCode =>
      Object.hash(root, rootLabel, source, mode, colorSlot, members);
}

/// Snapshot of which elements the fanin / fanout overlay should
/// highlight on the next paint.
///
/// All other elements are dimmed at paint time. An [TraceOverlay.empty]
/// snapshot means "no overlay active — paint everything normally".
///
/// Several traces can be on show at once ([layers]); the three id sets are
/// then their union, so every reader that asks only "is this element lit"
/// (zoom to selection, the filter view, a collaborator's view) reads the
/// overlay as before. With fewer than two layers the painter draws exactly
/// what it drew for one overlay; with two or more each trace takes its own
/// colour ([hasSeveralTraces]).
@immutable
class TraceOverlay {
  /// Creates a trace overlay snapshot.
  const TraceOverlay({
    required this.mode,
    required this.highlightedCellIds,
    required this.highlightedEdgeIds,
    required this.highlightedBoundaryPortIds,
    this.layers = const <TraceLayer>[],
    this.leavingPinIds = const <String>{},
  });

  /// The overlay of [layers]: their union, in the mode of the last one.
  /// No layers is [empty].
  factory TraceOverlay.ofLayers(List<TraceLayer> layers) {
    if (layers.isEmpty) return empty;
    return TraceOverlay(
      mode: layers.last.mode,
      highlightedCellIds: <String>{
        for (final l in layers) ...l.members.highlightedCellIds,
      },
      highlightedEdgeIds: <String>{
        for (final l in layers) ...l.members.highlightedEdgeIds,
      },
      highlightedBoundaryPortIds: <String>{
        for (final l in layers) ...l.members.highlightedBoundaryPortIds,
      },
      layers: List<TraceLayer>.unmodifiable(layers),
      leavingPinIds: <String>{
        for (final l in layers) ...l.members.leavingPinIds,
      },
    );
  }

  /// Empty overlay — paint normally.
  static const TraceOverlay empty = TraceOverlay(
    mode: null,
    highlightedCellIds: <String>{},
    highlightedEdgeIds: <String>{},
    highlightedBoundaryPortIds: <String>{},
  );

  /// Active mode — `null` when [isEmpty].
  final TraceOverlayMode? mode;

  /// Set of cell ids the painter should keep at full intensity.
  final Set<String> highlightedCellIds;

  /// Set of edge ids (from the laid-out graph) the painter should
  /// keep at full intensity.
  final Set<String> highlightedEdgeIds;

  /// Set of boundary-port ids the painter should keep at full
  /// intensity.
  final Set<String> highlightedBoundaryPortIds;

  /// The traces on show, oldest first; empty for an overlay set whole (a
  /// peer's cone, a single computed membership).
  final List<TraceLayer> layers;

  /// The pins where a trace that follows the signal across module
  /// boundaries carries on outside the scope on show: pins of submodule
  /// instances (`<instance>:<port>`) it passes into or out of, and the
  /// scope's own boundary ports (`port:<name>`) through which it carries on
  /// in the parent module. The painter marks each one. Empty for a trace
  /// that stays in the scope.
  final Set<String> leavingPinIds;

  /// True when no overlay is active.
  bool get isEmpty =>
      mode == null &&
      highlightedCellIds.isEmpty &&
      highlightedEdgeIds.isEmpty &&
      highlightedBoundaryPortIds.isEmpty &&
      leavingPinIds.isEmpty;

  /// True when two or more traces are on show, each drawn in its own colour.
  bool get hasSeveralTraces => layers.length > 1;

  /// True when [id] is part of the highlighted cell set.
  bool highlightsCell(String id) => highlightedCellIds.contains(id);

  /// True when [id] is part of the highlighted edge set.
  bool highlightsEdge(String id) => highlightedEdgeIds.contains(id);

  /// True when [id] is part of the highlighted boundary-port set.
  bool highlightsBoundaryPort(String id) =>
      highlightedBoundaryPortIds.contains(id);

  /// The traces that reach cell [id], oldest first.
  List<TraceLayer> layersOfCell(String id) => <TraceLayer>[
    for (final l in layers)
      if (l.members.highlightsCell(id)) l,
  ];

  /// The traces that reach wire [id], oldest first.
  List<TraceLayer> layersOfEdge(String id) => <TraceLayer>[
    for (final l in layers)
      if (l.members.highlightsEdge(id)) l,
  ];

  /// Whether a trace drawn by [source] is on show. An overlay set whole,
  /// with no layers, counts as any source: it is cleared by every narrower
  /// clear, as it always was.
  bool hasSource(TraceSource source) {
    if (layers.isEmpty) return !isEmpty;
    return layers.any((l) => l.source == source);
  }

  /// True when the trace carries on outside the scope through the pin or
  /// boundary port [id] ([leavingPinIds]).
  bool leavesAt(String id) => leavingPinIds.contains(id);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TraceOverlay) return false;
    if (other.mode != mode) return false;
    if (other.highlightedCellIds.length != highlightedCellIds.length) {
      return false;
    }
    for (final id in highlightedCellIds) {
      if (!other.highlightedCellIds.contains(id)) return false;
    }
    if (other.highlightedEdgeIds.length != highlightedEdgeIds.length) {
      return false;
    }
    for (final id in highlightedEdgeIds) {
      if (!other.highlightedEdgeIds.contains(id)) return false;
    }
    if (other.highlightedBoundaryPortIds.length !=
        highlightedBoundaryPortIds.length) {
      return false;
    }
    for (final id in highlightedBoundaryPortIds) {
      if (!other.highlightedBoundaryPortIds.contains(id)) return false;
    }
    if (other.layers.length != layers.length) return false;
    for (var i = 0; i < layers.length; i++) {
      if (other.layers[i] != layers[i]) return false;
    }
    if (other.leavingPinIds.length != leavingPinIds.length) return false;
    for (final id in leavingPinIds) {
      if (!other.leavingPinIds.contains(id)) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    mode,
    Object.hashAllUnordered(highlightedCellIds),
    Object.hashAllUnordered(highlightedEdgeIds),
    Object.hashAllUnordered(highlightedBoundaryPortIds),
    Object.hashAll(layers),
    Object.hashAllUnordered(leavingPinIds),
  );
}
