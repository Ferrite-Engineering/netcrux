// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';

/// Which way a cone view walks from its root.
enum ConeViewDirection {
  /// The drivers of the root: what feeds it, level by level.
  fanIn,

  /// The drivers and the loads of the root together.
  fanInAndFanOut,
}

/// The depth a cone view starts at when nothing chose another one.
const int kDefaultConeViewDepth = 2;

/// The depth-limited cone views offered, in levels. One level is the
/// one-step fan-in or fan-out trace; every other entry walks that many
/// levels. The cone with no limit ([ConeViewRequest.depth] null) is the Pro
/// form.
const List<int> kConeViewDepths = <int>[1, 2, 3, 4, 6, 8];

/// What a cone view lays out: the neighbourhood of [root] in [scope], walked
/// [direction] for [depth] levels.
///
/// A cone view replaces the scope's full layout on the canvas with a layout
/// of the cone's cells alone. It belongs to the scope it was made in: the
/// canvas shows it only while that scope is selected.
@immutable
class ConeViewRequest {
  /// Creates a request.
  const ConeViewRequest({
    required this.scope,
    required this.root,
    this.direction = ConeViewDirection.fanIn,
    this.depth = kDefaultConeViewDepth,
    this.stayInScope = false,
  });

  /// The scope the cone is cut from.
  final HierarchyNode scope;

  /// The element the cone grows from: a cell, a pin, a wire or a boundary
  /// port of [scope].
  final SelectedElement root;

  /// Which way the walk goes.
  final ConeViewDirection direction;

  /// How many levels the walk takes, or null for the whole cone to the
  /// scope's boundary and its registers' far side (the Pro form).
  final int? depth;

  /// Whether the walk stops at [scope]'s ports and steps through its
  /// submodule instances as cells (Stay in this scope), as every cone view
  /// did before netcrux#104. Off, the walk follows the signal into
  /// submodules and out into the parent module, which are drawn as frames.
  final bool stayInScope;

  /// Whether the walk has no depth limit.
  bool get isTransitive => depth == null;

  /// A copy with [direction] replaced.
  ConeViewRequest withDirection(ConeViewDirection direction) => ConeViewRequest(
    scope: scope,
    root: root,
    direction: direction,
    depth: depth,
    stayInScope: stayInScope,
  );

  /// A copy with [depth] replaced; null makes the walk unlimited.
  ConeViewRequest withDepth(int? depth) => ConeViewRequest(
    scope: scope,
    root: root,
    direction: direction,
    depth: depth,
    stayInScope: stayInScope,
  );

  /// A copy with [stayInScope] replaced.
  ConeViewRequest withStayInScope(bool stayInScope) => ConeViewRequest(
    scope: scope,
    root: root,
    direction: direction,
    depth: depth,
    stayInScope: stayInScope,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConeViewRequest &&
          other.scope == scope &&
          other.root == root &&
          other.direction == direction &&
          other.depth == depth &&
          other.stayInScope == stayInScope);

  @override
  int get hashCode => Object.hash(scope, root, direction, depth, stayInScope);

  @override
  String toString() =>
      'ConeViewRequest(${scope.path}, $root, $direction, depth: $depth'
      '${stayInScope ? ', stay in scope' : ''})';
}

/// A module a cone view crossed into, drawn as a frame around the cells the
/// cone holds in it: the submodule instance's node turned into a container,
/// with the pins the cone uses on its edge.
@immutable
class ConeFrame {
  /// Creates a frame.
  const ConeFrame({
    required this.id,
    required this.instanceName,
    required this.moduleName,
    required this.scope,
    required this.pins,
    this.parentId,
  });

  /// The drawn id of the submodule instance, which is also the frame's
  /// layout node id.
  final String id;

  /// The instance name in the enclosing module.
  final String instanceName;

  /// The module the instance is of.
  final String moduleName;

  /// The scope inside the frame.
  final HierarchyNode scope;

  /// The pins on the frame's edge, under drawn ids (`<frame>:<port>`), in
  /// the module's port order.
  final List<SchematicPort> pins;

  /// The frame this one sits in, or null for a frame at the drawing's root.
  final String? parentId;

  /// The text on the frame: `<instance> (<module>)`.
  String get title => '$instanceName ($moduleName)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ConeFrame) return false;
    if (other.id != id ||
        other.instanceName != instanceName ||
        other.moduleName != moduleName ||
        other.scope != scope ||
        other.parentId != parentId ||
        other.pins.length != pins.length) {
      return false;
    }
    for (var i = 0; i < pins.length; i++) {
      if (other.pins[i] != pins[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    instanceName,
    moduleName,
    scope,
    parentId,
    Object.hashAll(pins),
  );

  @override
  String toString() => 'ConeFrame($id, $title, pins: ${pins.length})';
}

/// What the canvas shows when its layout is a cone view: the [request] it
/// answers and how many cells the whole scope holds, so the cone can be
/// described against it.
///
/// A cone that crossed module boundaries also carries its [frames], outer
/// frames before the frames inside them, and the [origins] of every drawn id
/// that is not the scope's own.
@immutable
class ConeViewExtent {
  /// Creates an extent.
  const ConeViewExtent({
    required this.request,
    required this.scopeCellCount,
    this.frames = const <ConeFrame>[],
    this.origins = const <String, ElementOrigin>{},
    this.crossingFellBack = false,
  });

  /// The cone the layout is of.
  final ConeViewRequest request;

  /// The number of cells in the whole scope.
  final int scopeCellCount;

  /// The modules the cone crossed into, drawn as frames; empty for a cone
  /// that stayed in its scope.
  final List<ConeFrame> frames;

  /// Where each drawn cell, frame, wire and boundary port of another scope
  /// really lives, by drawn id. A pin's origin is its cell's.
  final Map<String, ElementOrigin> origins;

  /// Whether the cone left its scope but could not be drawn across module
  /// boundaries (a drawn id would name two things, or a frame's instance is
  /// not drawn in its parent), so the layout is the cone walked in one scope,
  /// as Stay in this scope gives it. The bar then shows Stay in this scope
  /// on and fixed, so it never claims a crossing it does not draw.
  final bool crossingFellBack;

  /// Whether the cone left its scope.
  bool get crossesScopes => frames.isNotEmpty;

  /// [element], drawn on this cone's canvas, with its [ElementOrigin]
  /// attached when it belongs to another scope; otherwise [element].
  SelectedElement place(SelectedElement element) {
    if (origins.isEmpty) return element;
    switch (element) {
      case SelectedElementNone():
        return element;
      case SelectedElementCell(:final cellId):
        final origin = origins[cellId];
        return origin == null
            ? element
            : SelectedElementCell(cellId: cellId, origin: origin);
      case SelectedElementPort(:final cellId, :final portId, :final portName):
        final origin = origins[cellId];
        return origin == null
            ? element
            : SelectedElementPort(
                cellId: cellId,
                portId: portId,
                portName: portName,
                origin: origin,
              );
      case SelectedElementBoundaryPort(:final portId, :final portName):
        final origin = origins[portId];
        return origin == null
            ? element
            : SelectedElementBoundaryPort(
                portId: portId,
                portName: portName,
                origin: origin,
              );
      case SelectedElementWire(:final edgeId, :final netId):
        final origin = origins[edgeId];
        return origin == null
            ? element
            : SelectedElementWire(
                edgeId: edgeId,
                netId: netId,
                origin: origin,
              );
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ConeViewExtent ||
        other.request != request ||
        other.scopeCellCount != scopeCellCount ||
        other.crossingFellBack != crossingFellBack ||
        other.frames.length != frames.length ||
        other.origins.length != origins.length) {
      return false;
    }
    for (var i = 0; i < frames.length; i++) {
      if (other.frames[i] != frames[i]) return false;
    }
    for (final entry in origins.entries) {
      if (other.origins[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    request,
    scopeCellCount,
    crossingFellBack,
    Object.hashAll(frames),
  );
}
