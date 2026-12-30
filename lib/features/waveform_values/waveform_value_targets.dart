// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:ui' show Offset, Rect;

import 'package:crux_cxp/crux_cxp.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';

/// A net the schematic draws, as it is asked for and where its value goes.
@immutable
class WaveformValueTarget {
  /// Creates a target.
  const WaveformValueTarget({
    required this.netName,
    required this.path,
    required this.anchor,
  });

  /// The net's name in its scope's module.
  final String netName;

  /// The net's plain hierarchical name rooted at the design top, as
  /// CXP §9.13.2 reads it: `top.u_div.cnt_q`.
  final String path;

  /// Where the value goes, on the net's first drawn wire, in layout
  /// coordinates.
  final Offset anchor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WaveformValueTarget &&
          other.netName == netName &&
          other.path == path &&
          other.anchor == anchor);

  @override
  int get hashCode => Object.hash(netName, path, anchor);

  @override
  String toString() => 'WaveformValueTarget($path)';
}

/// The named nets [laidOut] draws for [scope], one per wire: each net with
/// at least one drawn strand, in name order, its value anchored on the
/// first drawn strand.
///
/// Left out: Yosys's own `$`-names and hidden names (no trace has them), a
/// net whose first drawn strand another name already labels (an alias, so
/// one wire never carries two labels), and a path longer than CXP allows
/// (`kCxpSignalPathMaxLength`).
/// Empty when [laidOut] is not the layout of [scope] (a layout in flight).
List<WaveformValueTarget> waveformValueTargets({
  required NetlistModel model,
  required HierarchyNode scope,
  required LaidOutGraph laidOut,
}) {
  final top = HierarchyNode.rootOf(model)?.moduleName;
  final module = scope.resolve(model);
  if (top == null ||
      module == null ||
      laidOut.isEmpty ||
      laidOut.graph.moduleName != scope.moduleName) {
    return const <WaveformValueTarget>[];
  }
  final edgeOfBit = <int, EdgeRoute>{};
  for (final edge in laidOut.layout.edges) {
    final bit = edge.netId;
    if (bit == null || edge.points.length < 2) continue;
    edgeOfBit.putIfAbsent(bit, () => edge);
  }
  final prefix = <String>[top, ...scope.path].map(_segment).join('.');
  final labelled = <int>{};
  final targets = <WaveformValueTarget>[];
  final names = module.nets.keys.toList()..sort();
  for (final name in names) {
    final net = module.nets[name]!;
    if (net.hideName || name.isEmpty || name.startsWith(r'$')) continue;
    int? bit;
    EdgeRoute? edge;
    for (final ref in net.bits) {
      if (ref is! NetBit) continue;
      final drawn = edgeOfBit[ref.netId];
      if (drawn == null) continue;
      bit = ref.netId;
      edge = drawn;
      break;
    }
    if (bit == null || edge == null || !labelled.add(bit)) continue;
    final path = '$prefix.${_segment(name)}';
    if (path.length > kCxpSignalPathMaxLength) continue;
    targets.add(
      WaveformValueTarget(
        netName: name,
        path: path,
        anchor: waveformValueAnchor(edge),
      ),
    );
  }
  return targets;
}

/// [targets] with those whose anchor lies in [visible] first, each group in
/// its own order; [targets] as given when [visible] is null.
List<WaveformValueTarget> visibleTargetsFirst(
  List<WaveformValueTarget> targets,
  Rect? visible,
) {
  if (visible == null) return targets;
  return <WaveformValueTarget>[
    for (final t in targets)
      if (visible.contains(t.anchor)) t,
    for (final t in targets)
      if (!visible.contains(t.anchor)) t,
  ];
}

/// The middle of [edge]'s longest segment: the stretch of wire with the
/// most room beside it for a label.
Offset waveformValueAnchor(EdgeRoute edge) {
  final points = edge.points;
  var best = 0;
  var bestLength = -1.0;
  for (var i = 0; i + 1 < points.length; i++) {
    final dx = points[i + 1].x - points[i].x;
    final dy = points[i + 1].y - points[i].y;
    final length = dx * dx + dy * dy;
    if (length > bestLength) {
      bestLength = length;
      best = i;
    }
  }
  final a = points[best];
  final b = points[best + 1];
  return Offset((a.x + b.x) / 2, (a.y + b.y) / 2);
}

/// One name as it goes into a path: as the netlist writes it.
///
/// A `.` in a netlist name is most often a flattened hierarchy
/// (`u_div.cnt_q` in the top of a flattened design), which the trace holds
/// as scopes, so it is left to separate segments. When the name was instead
/// an escaped identifier, the trace splits its own name the same way
/// (CXP §9.13.2) and the path is `unknown_path`: no value, never another
/// wire's.
String _segment(String name) => name;
