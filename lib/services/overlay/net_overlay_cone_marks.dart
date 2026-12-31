// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// The overlay marks a cone view that crossed module boundaries draws, by
/// its drawn ids: the marks of every scope the cone is drawn over, each
/// moved to the ids the drawing gave that scope's elements, and merged.
///
/// [scope] is the cone's own scope, [cone] the cone's extent (its frames and
/// the [ConeViewExtent.origins] of every drawn id of another scope), and
/// [graph] the drawn graph, which holds the net id each wire of another
/// scope is drawn with.
///
/// * The own scope's cells, pins and wires keep their ids; so do its ports
///   when it is the outermost scope.
/// * A cell of another scope is the drawn cell (`<canonical path>.<cell>`,
///   or the frame for a submodule instance drawn as one), a pin the drawn
///   cell's pin, and a wire the net the drawing gave that (scope, net).
/// * A port of a scope drawn in a frame is the pin on its frame, when the
///   cone uses it; a port of the outermost scope, when that is another
///   scope than the own, its drawn port (`port:@<canonical path>/<name>`).
///
/// An element the cone does not draw is left out, as the painter leaves out
/// a mark it finds no element for. Two marks that land on one drawn id (an
/// instance's pin in the parent and the port of the child behind it, both
/// the pin on the frame) are layered in scope order, outer scopes first.
NetOverlayScopeMarks crossingConeOverlayMarks(
  NetOverlayResolution resolution, {
  required HierarchyNode scope,
  required ConeViewExtent cone,
  required SchematicGraph graph,
}) {
  // Each drawn id of another scope, by (scope, its own id); each drawn net,
  // by (scope, its own net id).
  final drawnIds = <HierarchyNode, Map<String, String>>{};
  final drawnNets = <HierarchyNode, Map<int, int>>{};
  for (final MapEntry(key: drawn, value: origin) in cone.origins.entries) {
    final localNet = origin.localNetId;
    if (localNet == null) {
      (drawnIds[origin.scope] ??= <String, String>{})[origin.localId] = drawn;
      continue;
    }
    final net = graph.findEdge(drawn)?.netId;
    if (net != null) {
      (drawnNets[origin.scope] ??= <int, int>{})[localNet] = net;
    }
  }
  final frameOf = <HierarchyNode, ConeFrame>{
    for (final frame in cone.frames) frame.scope: frame,
  };
  // Outer scopes first: the frames are listed outer first, and the scope
  // drawn at the root is the own scope or one with no frame.
  final scopes = <HierarchyNode>{
    for (final origin in cone.origins.values)
      if (!frameOf.containsKey(origin.scope)) origin.scope,
    if (!frameOf.containsKey(scope)) scope,
    for (final frame in cone.frames) frame.scope,
  };

  final cells = <String, NetOverlayLook>{};
  final pins = <String, NetOverlayLook>{};
  final ports = <String, NetOverlayLook>{};
  final nets = <int, NetOverlayLook>{};
  void put<K>(Map<K, NetOverlayLook> into, K key, NetOverlayLook look) {
    final before = into[key];
    into[key] = before == null ? look : _layered(before, look);
  }

  for (final node in scopes) {
    final marks = resolution.marksOf(node);
    if (marks.isEmpty) continue;
    final own = node == scope;
    final frame = frameOf[node];
    String? cellOf(String local) => own ? local : drawnIds[node]?[local];

    for (final MapEntry(key: id, value: look) in marks.cells.entries) {
      if (cellOf(id) case final drawn?) put(cells, drawn, look);
    }
    for (final MapEntry(key: id, value: look) in marks.pins.entries) {
      final cellId = cellIdOfPinId(id);
      if (cellId == null) continue;
      if (cellOf(cellId) case final drawn?) {
        put(pins, '$drawn:${id.substring(cellId.length + 1)}', look);
      }
    }
    for (final MapEntry(key: id, value: look) in marks.ports.entries) {
      if (!id.startsWith('port:')) continue;
      if (frame != null) {
        final pinId = '${frame.id}:${id.substring('port:'.length)}';
        if (frame.pins.any((pin) => pin.id == pinId)) put(pins, pinId, look);
        continue;
      }
      final drawn = own ? id : drawnIds[node]?[id];
      if (drawn != null) put(ports, drawn, look);
    }
    for (final MapEntry(key: id, value: look) in marks.nets.entries) {
      final drawn = own ? id : drawnNets[node]?[id];
      if (drawn != null) put(nets, drawn, look);
    }
  }
  return NetOverlayScopeMarks(
    cells: Map<String, NetOverlayLook>.unmodifiable(cells),
    pins: Map<String, NetOverlayLook>.unmodifiable(pins),
    ports: Map<String, NetOverlayLook>.unmodifiable(ports),
    nets: Map<int, NetOverlayLook>.unmodifiable(nets),
  );
}

/// [over] on top of [under], as two items on one element merge: each field
/// of [over] replacing [under]'s, the badge at the higher severity, every
/// finding kept.
NetOverlayLook _layered(NetOverlayLook under, NetOverlayLook over) {
  final a = under.severity;
  final b = over.severity;
  return NetOverlayLook(
    color: over.color ?? under.color,
    width: over.width ?? under.width,
    fill: over.fill ?? under.fill,
    label: over.label ?? under.label,
    severity: a == null || (b != null && b.index > a.index) ? b : a,
    notes: <NetOverlayNote>[...under.notes, ...over.notes],
  );
}
