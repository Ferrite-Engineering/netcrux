// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show Rect;

import 'package:crux_cxp/crux_cxp.dart' show RequestSignalValues;
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/features/viewer/providers/viewport_transform_notifier.dart';
import 'package:netcrux/features/waveform_values/waveform_cursors_provider.dart';
import 'package:netcrux/features/waveform_values/waveform_value_targets.dart';
import 'package:netcrux/features/waveform_values/waveform_values_session.dart';
import 'package:netcrux/services/remote/cxp/cxp_workspace_link.dart';

/// Whether this tab draws the values of its wires at the WaveCrux cursor
/// (View > Show Values from WaveCrux). Off by default, and each tab keeps
/// its own choice: a tab that never asked for values never shows any.
///
/// Declared at root and re-bound per tab by `netcrux_tab_overrides.dart`.
final NotifierProvider<WaveformValuesVisible, bool>
waveformValuesVisibleProvider = NotifierProvider<WaveformValuesVisible, bool>(
  WaveformValuesVisible.new,
  name: 'waveformValuesVisibleProvider',
);

/// The switch behind [waveformValuesVisibleProvider].
class WaveformValuesVisible extends Notifier<bool> {
  @override
  bool build() => false;

  /// Shows the values when hidden and hides them when shown.
  void toggle() => state = !state;
}

/// How a tab asks a peer for signal values. The shared runtime's
/// `requestSignalValues` in the app; a test overrides it with a fake peer.
/// Null while the CXP server is off, and then nothing is asked.
final Provider<WaveformValuesSender?> waveformValuesSenderProvider =
    Provider<WaveformValuesSender?>((ref) {
      final runtime = ref.watch(cruxCxpRuntimeProvider).value;
      if (runtime == null) return null;
      return runtime.requestSignalValues;
    }, name: 'waveformValuesSenderProvider');

/// What this tab draws of the values at the WaveCrux cursor, and for what
/// time ([WaveformValuesSession]).
///
/// Follows the most recent cursor of a WaveCrux peer on this tab's design
/// (`crux.design_id`, [waveformCursorFor]) and asks for the named nets the
/// tab's schematic draws in the scope on screen. Declared at root and
/// re-bound per tab by `netcrux_tab_overrides.dart`.
final NotifierProvider<WaveformValuesNotifier, WaveformValuesState>
waveformValuesProvider =
    NotifierProvider<WaveformValuesNotifier, WaveformValuesState>(
      WaveformValuesNotifier.new,
      name: 'waveformValuesProvider',
    );

/// Backs [waveformValuesProvider]: feeds a [WaveformValuesSession] what the
/// tab and the peers say, and publishes its state.
class WaveformValuesNotifier extends Notifier<WaveformValuesState> {
  WaveformValuesSession? _session;
  LaidOutGraph? _targetsOf;
  NetlistModel? _targetsModel;
  HierarchyNode? _targetsScope;
  Object? _targetsKey;
  List<WaveformValueTarget> _targets = const <WaveformValueTarget>[];

  @override
  WaveformValuesState build() {
    // Nothing else is read while the toggle is off: a tab that never asked
    // for values never reads a cursor or walks its layout for them. Turning
    // it off rebuilds this, which disposes the session and its values.
    _session = null;
    if (!ref.watch(waveformValuesVisibleProvider)) {
      return WaveformValuesState.off;
    }
    _targetsOf = null;
    _targetsModel = null;
    _targetsScope = null;
    _targetsKey = null;
    _targets = const <WaveformValueTarget>[];
    final session = WaveformValuesSession(send: _send);
    _session = session;
    ref
      ..onDispose(session.dispose)
      ..listen<Map<String, WaveformCursor>>(
        waveformCursorsProvider,
        (_, _) => _refresh(),
      )
      ..listen<Object?>(currentProjectProvider, (_, _) => _refresh())
      ..listen<Object?>(hierarchyTreeProvider, (_, _) => _refresh())
      ..listen<Object?>(currentLaidOutGraphProvider, (_, _) => _refresh())
      ..listen<Object?>(waveformValuesSenderProvider, (_, _) => _refresh());
    _refresh();
    session.onChanged = (next) => state = next;
    return session.state;
  }

  Future<CruxCxpSignalValuesDelivery> _send(
    String peerId,
    RequestSignalValues request,
  ) {
    final sender = ref.read(waveformValuesSenderProvider);
    if (sender == null) {
      return Future<CruxCxpSignalValuesDelivery>.syncValue((
        delivered: false,
        ack: null,
        error: null,
        superseded: false,
      ));
    }
    return sender(peerId, request);
  }

  void _refresh() {
    final session = _session;
    if (session == null) return;
    final designId = cxpDesignIdForProject(ref.read(currentProjectProvider));
    final cursor = waveformCursorFor(
      ref.read(waveformCursorsProvider),
      designId,
    );
    final laidOut = ref.read(currentLaidOutGraphProvider).value;
    final tree = ref.read(hierarchyTreeProvider);
    final model = tree.model;
    final scope = tree.selected;
    if (!identical(laidOut, _targetsOf) ||
        !identical(model, _targetsModel) ||
        scope != _targetsScope) {
      _targetsOf = laidOut;
      _targetsModel = model;
      _targetsScope = scope;
      _targetsKey = Object();
      _targets = laidOut == null || model == null || scope == null
          ? const <WaveformValueTarget>[]
          : waveformValueTargets(model: model, scope: scope, laidOut: laidOut);
    }
    // On whenever this notifier has a session: the toggle is on. With the
    // CXP server off there are no peers, so no cursor, and the tab waits.
    session.update(
      enabled: true,
      cursor: cursor,
      targets: _targets,
      targetsKey: _targetsKey,
      visible: _visibleRect,
    );
  }

  /// The part of the layout on screen, or null before the canvas has a size.
  Rect? _visibleRect() {
    final notifier = ref.read(viewportTransformProvider.notifier);
    final size = notifier.viewportSize;
    final transform = ref.read(viewportTransformProvider);
    if (size == null || transform.zoom <= 0) return null;
    return Rect.fromLTRB(
      -transform.offset.dx / transform.zoom,
      -transform.offset.dy / transform.zoom,
      (size.width - transform.offset.dx) / transform.zoom,
      (size.height - transform.offset.dy) / transform.zoom,
    );
  }
}
