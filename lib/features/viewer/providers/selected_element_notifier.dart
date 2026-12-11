// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/selection/selection.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'selected_element_notifier.g.dart';

/// Per-canvas multi-selection state.
///
/// Holds the current [Selection] (zero, one, or many elements with a
/// [Selection.primary] anchor). Modifier-key click semantics from the
/// gesture handler:
///
/// - Plain click → [select] (replaces with a single element)
/// - Shift-click → [addToSelection] (adds + anchors primary)
/// - Cmd/Ctrl-click → [toggleInSelection] (adds or removes)
/// - Esc → [clear]
///
/// Declared at root and re-bound per tab by `netcrux_tab_overrides.dart`,
/// so every tab keeps its own selection (mirrors WaveCrux).
@Riverpod(keepAlive: true)
class SelectedElementNotifier extends _$SelectedElementNotifier {
  @override
  Selection build() => Selection.empty;

  bool _appliedFromPeer = false;
  bool _notifyIfUnchanged = false;

  /// Whether the current selection was written by [selectFromPeer] or
  /// [replaceFromPeer], that is, applied because a cross-probe peer asked for
  /// it, and not since replaced by any other write.
  ///
  /// The CXP outbound emitter reads this when the selection changes and does
  /// not re-broadcast a peer's selection as NetCrux's own: two apps that both
  /// echoed what they received kept a multi-register selection bouncing
  /// between them without end. It is a mark on the write, not a comparison of
  /// values, so a user pick of the very element a peer selected still goes
  /// out.
  bool get appliedFromPeer => _appliedFromPeer;

  /// Replaces the current selection with a single-element selection
  /// containing [element]. Plain (no-modifier) click. Selecting the
  /// none sentinel clears the selection.
  ///
  /// Re-selecting the element already selected is silent, unless a peer put
  /// it there: then the click makes it the user's own selection, and the
  /// listeners (the CXP outbound emitter) are told even though the value did
  /// not change.
  void select(SelectedElement element) {
    final next = Selection.single(element);
    final reclaim = _appliedFromPeer;
    _appliedFromPeer = false;
    if (state == next && !reclaim) return;
    _notifyIfUnchanged = reclaim;
    try {
      state = next;
    } finally {
      _notifyIfUnchanged = false;
    }
  }

  /// Replaces the current selection with [selection] verbatim. Used
  /// by the session restore path to install a previously-persisted
  /// selection without re-running the gesture-handler dispatch.
  void replace(Selection selection) {
    _appliedFromPeer = false;
    if (state == selection) return;
    state = selection;
  }

  /// [select] on a cross-probe peer's behalf (an inbound `notify_selection`
  /// or `request_highlight`), marking the write so the CXP outbound emitter
  /// does not send it back out. See [appliedFromPeer].
  void selectFromPeer(SelectedElement element) {
    _appliedFromPeer = true;
    final next = Selection.single(element);
    if (state == next) return;
    state = next;
  }

  /// [replace] on a cross-probe peer's behalf, such as the registers of a
  /// received timing path. See [selectFromPeer].
  void replaceFromPeer(Selection selection) {
    _appliedFromPeer = true;
    if (state == selection) return;
    state = selection;
  }

  /// Toggles [element] in the selection — adds it if absent, removes
  /// it if present. Cmd/Ctrl-click semantics. Promotes [element] to
  /// primary when added.
  void toggleInSelection(SelectedElement element) {
    _appliedFromPeer = false;
    final next = state.toggleElement(element);
    if (state == next) return;
    state = next;
  }

  /// Adds [element] to the selection without removing existing
  /// elements. Shift-click semantics. Promotes [element] to primary
  /// even when already present (so the inspector follows the click).
  void addToSelection(SelectedElement element) {
    _appliedFromPeer = false;
    final next = state.addElement(element);
    if (state == next) return;
    state = next;
  }

  /// Drops the selection back to empty. Wired to Esc and to scope
  /// changes (the breadcrumb push/pop clears the previous scope's
  /// selection because the cell ids no longer resolve).
  void clear() {
    _appliedFromPeer = false;
    if (state.isEmpty) return;
    state = Selection.empty;
  }

  @override
  bool updateShouldNotify(Selection previous, Selection next) =>
      _notifyIfUnchanged || previous != next;
}
