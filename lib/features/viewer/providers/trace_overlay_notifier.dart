// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'trace_overlay_notifier.g.dart';

/// Per-canvas tracing overlay.
///
/// The trace service computes the highlighted set from the current
/// selection + graph + mode, then writes it here. The painter watches
/// this provider; when non-empty, every cell / edge / port not in the
/// highlight set is rendered with the dim color from the design system.
///
/// Several traces can be on show at once. [add] keeps the traces already
/// there, each with its own palette slot; [remove] takes one away, the
/// narrower clears ([removeSource]) take away one command's traces, and
/// [clear] (Escape) takes them all. [set] replaces everything with one
/// overlay, for a caller that draws a single membership (a peer's cone).
@Riverpod(keepAlive: true)
class TraceOverlayNotifier extends _$TraceOverlayNotifier {
  @override
  TraceOverlay build() => TraceOverlay.empty;

  /// Replaces the overlay, every trace on show included, with [overlay].
  void set(TraceOverlay overlay) {
    if (state == overlay) return;
    state = overlay;
  }

  /// Adds the trace from [root] (written [rootLabel] in the legend) drawn by
  /// [source], reaching [members], to the traces on show.
  ///
  /// The traces already on show stay. A trace the same as one on show (same
  /// root, command and direction) replaces it in place and keeps its colour.
  /// A new trace takes the lowest palette slot no trace on show holds, so a
  /// removed trace's colour is the next one given out. An overlay that was
  /// [set] whole has no root to list and is replaced. Empty [members] add
  /// nothing.
  void add({
    required SelectedElement root,
    required String rootLabel,
    required TraceSource source,
    required TraceOverlay members,
  }) {
    if (members.isEmpty) return;
    final current = state.layers;
    final flat = TraceOverlay(
      mode: members.mode ?? TraceOverlayMode.fanin,
      highlightedCellIds: members.highlightedCellIds,
      highlightedEdgeIds: members.highlightedEdgeIds,
      highlightedBoundaryPortIds: members.highlightedBoundaryPortIds,
      leavingPinIds: members.leavingPinIds,
    );
    final candidate = TraceLayer(
      root: root,
      rootLabel: rootLabel,
      source: source,
      mode: flat.mode!,
      colorSlot: nextTraceSlot(current),
      members: flat,
    );
    final same = current.indexWhere((l) => l.isSameTraceAs(candidate));
    final List<TraceLayer> next;
    if (same >= 0) {
      next = <TraceLayer>[...current];
      next[same] = current[same].copyWith(members: flat);
    } else {
      next = <TraceLayer>[...current, candidate];
    }
    set(TraceOverlay.ofLayers(next));
  }

  /// Removes the trace holding palette slot [colorSlot]. No trace left is
  /// the empty overlay.
  void remove(int colorSlot) {
    final next = <TraceLayer>[
      for (final l in state.layers)
        if (l.colorSlot != colorSlot) l,
    ];
    if (next.length == state.layers.length) return;
    set(TraceOverlay.ofLayers(next));
  }

  /// Removes every trace [source] drew, leaving the others. An overlay that
  /// was [set] whole is cleared, as every narrower clear always cleared it.
  void removeSource(TraceSource source) {
    if (state.layers.isEmpty) {
      clear();
      return;
    }
    final next = <TraceLayer>[
      for (final l in state.layers)
        if (l.source != source) l,
    ];
    if (next.length == state.layers.length) return;
    set(TraceOverlay.ofLayers(next));
  }

  /// Clears the overlay — paint normally on the next frame.
  void clear() {
    if (state.isEmpty) return;
    state = TraceOverlay.empty;
  }
}

/// The lowest palette slot none of [layers] holds.
int nextTraceSlot(List<TraceLayer> layers) {
  final taken = <int>{for (final l in layers) l.colorSlot};
  var slot = 0;
  while (taken.contains(slot)) {
    slot++;
  }
  return slot;
}
