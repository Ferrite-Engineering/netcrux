// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';

/// Discriminated union of every kind of element the schematic canvas
/// can have selected.
///
/// Value-typed: two equal selections compare equal. Used as the state
/// of the per-canvas selection notifier and the payload of the canvas
/// hit-tester.
///
/// The ids are the ones the canvas draws. An element of another module drawn
/// in a cone view that crossed a module boundary also carries its [origin]:
/// the scope it lives in and its id there ([local]), so whatever names it
/// outside the canvas (a cross-probe, Copy Path, a link) names its real
/// hierarchical path.
@immutable
sealed class SelectedElement {
  const SelectedElement._();

  /// No current selection.
  const factory SelectedElement.none() = SelectedElementNone;

  /// Selection of a cell instance.
  const factory SelectedElement.cell({
    required String cellId,
    ElementOrigin? origin,
  }) = SelectedElementCell;

  /// Selection of a port on a cell.
  const factory SelectedElement.port({
    required String cellId,
    required String portId,
    required String portName,
    ElementOrigin? origin,
  }) = SelectedElementPort;

  /// Selection of a module boundary port (drawn at the canvas edge).
  const factory SelectedElement.boundaryPort({
    required String portId,
    required String portName,
    ElementOrigin? origin,
  }) = SelectedElementBoundaryPort;

  /// Selection of a wire (edge in the laid-out graph).
  const factory SelectedElement.wire({
    required String edgeId,
    required int netId,
    ElementOrigin? origin,
  }) = SelectedElementWire;

  /// True for the [SelectedElement.none] sentinel.
  bool get isNone => this is SelectedElementNone;

  /// Where the element really lives, when that is not the scope on show;
  /// null for an element of the scope on show.
  ElementOrigin? get origin => null;

  /// This element under the ids its own scope gives it ([origin]'s), with no
  /// origin; the element itself when it has none.
  SelectedElement get local;

  /// This element under its drawn ids, with no origin: what the canvas's own
  /// walks (the keyboard's) compare by.
  SelectedElement get dropOrigin => switch (this) {
    SelectedElementNone() => this,
    SelectedElementCell(:final cellId, :final origin) =>
      origin == null ? this : SelectedElementCell(cellId: cellId),
    SelectedElementPort(
      :final cellId,
      :final portId,
      :final portName,
      :final origin,
    ) =>
      origin == null
          ? this
          : SelectedElementPort(
              cellId: cellId,
              portId: portId,
              portName: portName,
            ),
    SelectedElementBoundaryPort(
      :final portId,
      :final portName,
      :final origin,
    ) =>
      origin == null
          ? this
          : SelectedElementBoundaryPort(portId: portId, portName: portName),
    SelectedElementWire(:final edgeId, :final netId, :final origin) =>
      origin == null ? this : SelectedElementWire(edgeId: edgeId, netId: netId),
  };

  /// The scope the element lives in: [origin]'s scope, or [shown] (the scope
  /// on show) for an element without one.
  HierarchyNode? scopeIn(HierarchyNode? shown) => origin?.scope ?? shown;
}

/// No-selection sentinel.
final class SelectedElementNone extends SelectedElement {
  /// Creates a none-sentinel.
  const SelectedElementNone() : super._();

  @override
  SelectedElement get local => const SelectedElementNone();

  @override
  bool operator ==(Object other) => other is SelectedElementNone;

  @override
  int get hashCode => 0;
}

/// Cell selection.
final class SelectedElementCell extends SelectedElement {
  /// Selects the cell instance with [cellId].
  const SelectedElementCell({required this.cellId, this.origin}) : super._();

  /// Cell instance id (matches `SchematicCell.id`).
  final String cellId;

  @override
  final ElementOrigin? origin;

  @override
  SelectedElement get local {
    final o = origin;
    if (o == null) return this;
    return SelectedElementCell(cellId: o.localId);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SelectedElementCell &&
          other.cellId == cellId &&
          other.origin == origin);

  @override
  int get hashCode => Object.hash(SelectedElementCell, cellId, origin);
}

/// Port selection on a cell.
final class SelectedElementPort extends SelectedElement {
  /// Creates a port selection.
  const SelectedElementPort({
    required this.cellId,
    required this.portId,
    required this.portName,
    this.origin,
  }) : super._();

  /// Cell that hosts the port.
  final String cellId;

  /// Full port id (`<cellName>:<portName>`).
  final String portId;

  /// Bare port name (`A`, `Y`, `CLK`).
  final String portName;

  /// The origin of the port's cell.
  @override
  final ElementOrigin? origin;

  @override
  SelectedElement get local {
    final o = origin;
    if (o == null) return this;
    return SelectedElementPort(
      cellId: o.localId,
      portId: '${o.localId}:$portName',
      portName: portName,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SelectedElementPort &&
          other.cellId == cellId &&
          other.portId == portId &&
          other.portName == portName &&
          other.origin == origin);

  @override
  int get hashCode =>
      Object.hash(SelectedElementPort, cellId, portId, portName, origin);
}

/// Module boundary port selection.
final class SelectedElementBoundaryPort extends SelectedElement {
  /// Creates a boundary port selection.
  const SelectedElementBoundaryPort({
    required this.portId,
    required this.portName,
    this.origin,
  }) : super._();

  /// Full id (`port:<name>`).
  final String portId;

  /// Bare port name.
  final String portName;

  @override
  final ElementOrigin? origin;

  @override
  SelectedElement get local {
    final o = origin;
    if (o == null) return this;
    return SelectedElementBoundaryPort(portId: o.localId, portName: portName);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SelectedElementBoundaryPort &&
          other.portId == portId &&
          other.portName == portName &&
          other.origin == origin);

  @override
  int get hashCode =>
      Object.hash(SelectedElementBoundaryPort, portId, portName, origin);
}

/// Wire selection.
final class SelectedElementWire extends SelectedElement {
  /// Creates a wire selection.
  const SelectedElementWire({
    required this.edgeId,
    required this.netId,
    this.origin,
  }) : super._();

  /// Edge id from the laid-out graph.
  final String edgeId;

  /// Underlying Yosys net id this wire carries. For a wire of another module
  /// in a cone view, a negative id the cone gives that module's net
  /// ([origin] holds the real one).
  final int netId;

  @override
  final ElementOrigin? origin;

  @override
  SelectedElement get local {
    final o = origin;
    if (o == null) return this;
    return SelectedElementWire(
      edgeId: o.localId,
      netId: o.localNetId ?? netId,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SelectedElementWire &&
          other.edgeId == edgeId &&
          other.netId == netId &&
          other.origin == origin);

  @override
  int get hashCode => Object.hash(SelectedElementWire, edgeId, netId, origin);
}
