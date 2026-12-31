// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';

/// Where an element drawn on the canvas really lives, when that is not the
/// scope the canvas shows: a cell, pin, wire or frame of another module drawn
/// inside a cone view that crossed a module boundary (netcrux#104).
///
/// The drawn id of such an element is made unique across the modules
/// (`top.u_mid.g_and`); [scope] and [localId] are the scope and the id that
/// scope's own schematic gives it (`g_and` in `top.u_mid`), which is what a
/// cross-probe, a copied path and a link must name.
@immutable
class ElementOrigin {
  /// Creates an origin.
  const ElementOrigin({
    required this.scope,
    required this.localId,
    this.localNetId,
  });

  /// The scope the element belongs to.
  final HierarchyNode scope;

  /// The element's id in [scope]'s schematic: a cell id for a cell, a pin
  /// (its cell) or a frame (the submodule instance), `port:<name>` for a
  /// boundary port, `e_<net>_<k>` for a wire.
  final String localId;

  /// For a wire, the net id in [scope]'s module.
  final int? localNetId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ElementOrigin &&
          other.scope == scope &&
          other.localId == localId &&
          other.localNetId == localNetId);

  @override
  int get hashCode => Object.hash(scope, localId, localNetId);

  @override
  String toString() => 'ElementOrigin(${scope.path.join('.')}, $localId)';
}
