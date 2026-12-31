// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/crossing_cone.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';

/// Extension point that walks the whole cone of an element, with no depth
/// limit, for a cone view laid out at all levels. Pro feature.
///
/// The depth-limited cone views are open core and walk the graph in this
/// repository (`coneMembership`, `crossingConeMembership`). The cone with no
/// limit is the Pro form, so it is resolved by the Pro overlay, which binds
/// an implementation only for a licence that admits it. Open core binds
/// none, and a cone view at all levels then says it requires NetCrux Pro.
abstract interface class TransitiveConeResolver {
  /// The cells, boundary ports and wires of the whole cone of [root] in
  /// [graph], walked [mode] without leaving the scope: the cone with Stay in
  /// this scope on. Never throws; an element with no connectivity yields an
  /// empty or anchor-only overlay.
  ///
  /// [graph] is a whole scope that has not been laid out: a cone view
  /// resolves its cone before any layout runs.
  Future<TraceOverlay> resolve(
    SchematicGraph graph,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  );

  /// The whole cone of [root] in [graphs]' scope, walked [mode], following
  /// the signal through module boundaries into submodules and out into the
  /// parent module: the cone with Stay in this scope off. Never throws.
  ///
  /// The open core draws the result as nested frames when it crossed a
  /// boundary, and lays out [resolve]'s cone when it did not.
  Future<CrossingCone> resolveCrossing(
    ConeScopeGraphs graphs,
    SelectedElement root,
    ConeOfInfluenceMode mode,
  );
}
