// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';

/// The number of sinks a net may have and still have every one of them
/// routed, when nothing else is chosen: Settings, Engines, High fan-out nets.
const int kDefaultFanoutSummaryLimit = 32;

/// The dash length, in layout units, of a wire of a net with a summary box,
/// on the canvas and in an SVG export.
const double kFanoutWireDash = 6;

/// The gap between two dashes; see [kFanoutWireDash].
const double kFanoutWireGap = 4;

/// How the sinks of a high-fanout net that are not drawn are gathered into
/// summary boxes.
enum FanoutGroupBy {
  /// One box per sink cell type (`$dff`, `sky130_fd_sc_hd__dfxtp_1`, ...).
  cellType,

  /// One box per submodule a sink sits in, read from a flattened cell
  /// name's hierarchical prefix (`u_core.u_alu`); the scope's own cells
  /// share one box.
  module,

  /// One box per pin role: clock, reset, enable or data
  /// (see `fanoutPinRoleOf`).
  pinRole,
}

/// The role a sink pin plays on its cell, for [FanoutGroupBy.pinRole].
enum FanoutPinRole {
  /// An edge-triggered clock input.
  clock,

  /// An asynchronous or synchronous reset, set, clear or preset input.
  reset,

  /// A clock enable, a latch enable or a memory port enable.
  enable,

  /// Every other input.
  data,
}

/// The options that decide which nets get summary boxes, and how their
/// hidden sinks are grouped.
@immutable
class FanoutSummaryOptions {
  /// Creates the options: nets with more than [limit] sinks route the first
  /// [limit] and gather the rest by [groupBy]. A [limit] of `0` (or less)
  /// turns the feature off.
  const FanoutSummaryOptions({
    this.limit = kDefaultFanoutSummaryLimit,
    this.groupBy = FanoutGroupBy.cellType,
  });

  /// No summary boxes: a net with more than `highFanoutEdgeCap` wires is
  /// left unrouted and drawn as an implied global net, as before the
  /// feature existed. Layout inputs built with it are byte for byte what
  /// they were.
  static const FanoutSummaryOptions off = FanoutSummaryOptions(limit: 0);

  /// The most sinks a net may have and still be routed to every one.
  final int limit;

  /// How the hidden sinks are grouped.
  final FanoutGroupBy groupBy;

  /// Whether summary boxes are made at all.
  bool get enabled => limit > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FanoutSummaryOptions &&
          other.limit == limit &&
          other.groupBy == groupBy);

  @override
  int get hashCode => Object.hash(limit, groupBy);

  @override
  String toString() => 'FanoutSummaryOptions($limit, ${groupBy.name})';
}

/// One summary box of a high-fanout net: the sinks of one group that are
/// not drawn with a wire of their own, and the wire the box gets instead.
///
/// The box is a node of the layout under [id]; its wire is a route under
/// [wireId], whose `e_<netId>_` prefix makes it a wire of the net for
/// selection and highlighting. The hidden sinks keep their own cells and
/// places in the layout; only their wires are unrouted.
@immutable
class FanoutSummary {
  /// Creates a summary box.
  const FanoutSummary({
    required this.netId,
    required this.index,
    required this.driverPortId,
    required this.groupBy,
    required this.groupKey,
    required this.sinkPortIds,
    required this.edgeIds,
  });

  /// The group key [FanoutSummary.groupKey] holds for sinks that are module
  /// ports rather than cell pins, whatever the grouping.
  static const String portsGroupKey = 'port:';

  /// The Yosys net id.
  final int netId;

  /// The box's place in its net's stack, from the top.
  final int index;

  /// The pin or module port that drives the net.
  final String driverPortId;

  /// How the net's hidden sinks were grouped.
  final FanoutGroupBy groupBy;

  /// What the box's sinks share: a cell type, a submodule path (empty for
  /// the scope's own cells), a [FanoutPinRole] name, or [portsGroupKey].
  final String groupKey;

  /// The hidden sink pins (`<cell>:<port>`, or `port:<name>` for a module
  /// port), in natural name order.
  final List<String> sinkPortIds;

  /// The schematic wire of each of [sinkPortIds], in the same order: the
  /// ids `netEdgeId` gives, which have no route in the layout.
  final List<String> edgeIds;

  /// How many sinks the box holds.
  int get count => sinkPortIds.length;

  /// The box's node id in the layout.
  String get id => fanoutSummaryNodeId(netId, index);

  /// The box's one pin, on its west face.
  String get inputPortId => '$id:in';

  /// The box's wire in the layout.
  String get wireId => fanoutSummaryWireId(netId, index);

  /// The [FanoutPinRole] the box gathers, for [FanoutGroupBy.pinRole];
  /// `null` for another grouping or for module ports.
  FanoutPinRole? get pinRole {
    if (groupBy != FanoutGroupBy.pinRole) return null;
    for (final role in FanoutPinRole.values) {
      if (role.name == groupKey) return role;
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! FanoutSummary) return false;
    if (other.netId != netId ||
        other.index != index ||
        other.driverPortId != driverPortId ||
        other.groupBy != groupBy ||
        other.groupKey != groupKey ||
        other.sinkPortIds.length != sinkPortIds.length ||
        other.edgeIds.length != edgeIds.length) {
      return false;
    }
    for (var i = 0; i < sinkPortIds.length; i++) {
      if (other.sinkPortIds[i] != sinkPortIds[i]) return false;
    }
    for (var i = 0; i < edgeIds.length; i++) {
      if (other.edgeIds[i] != edgeIds[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    netId,
    index,
    driverPortId,
    groupBy,
    groupKey,
    Object.hashAll(sinkPortIds),
  );

  @override
  String toString() =>
      'FanoutSummary($id, ${groupBy.name}:$groupKey, ${sinkPortIds.length})';
}

/// The layout node id of box [index] of net [netId]'s stack.
String fanoutSummaryNodeId(int netId, int index) => 'fanout:$netId:$index';

/// The layout route id of box [index] of net [netId]'s stack. Its
/// `e_<netId>_` prefix makes `netIdOfEdgeId` read the net from it, so the
/// box's wire lights with the rest of the net.
String fanoutSummaryWireId(int netId, int index) => 'e_${netId}_fanout$index';

/// The text a summary box shows for its group, before its count, when no
/// translation is at hand (`netcrux render`, a test): what the app's English
/// strings say. A Yosys internal type without its `$` and in capitals
/// (`$dff` becomes `DFF`), any other cell type as written, a submodule path
/// as written (`This scope` for the scope's own cells), a pin role's English
/// name (`Clock`), `Module ports` for module ports.
String fanoutGroupFallbackName(FanoutSummary summary) {
  if (summary.groupKey == FanoutSummary.portsGroupKey) return 'Module ports';
  switch (summary.groupBy) {
    case FanoutGroupBy.cellType:
      return fanoutCellTypeDisplayName(summary.groupKey);
    case FanoutGroupBy.module:
      return summary.groupKey.isEmpty ? 'This scope' : summary.groupKey;
    case FanoutGroupBy.pinRole:
      return switch (summary.pinRole) {
        FanoutPinRole.clock => 'Clock',
        FanoutPinRole.reset => 'Reset',
        FanoutPinRole.enable => 'Enable',
        FanoutPinRole.data || null => 'Data',
      };
  }
}

/// [type] as a summary box names it: a Yosys internal type (`$dff`,
/// `$_DFF_P_`) without its leading `$` and underscores and in capitals
/// (`DFF`, `DFF_P`), any other type as written.
String fanoutCellTypeDisplayName(String type) {
  if (!type.startsWith(r'$')) return type;
  var name = type.substring(1);
  while (name.startsWith('_')) {
    name = name.substring(1);
  }
  while (name.endsWith('_')) {
    name = name.substring(0, name.length - 1);
  }
  return name.isEmpty ? type : name.toUpperCase();
}

/// A summary box's label when no translation is at hand:
/// `<group> ×<count>`, the count grouped in thousands with commas, as the
/// app's English label writes it (`DFF ×1,534`), so `netcrux render` writes
/// the file Export as SVG writes under English.
String fanoutSummaryFallbackLabel(FanoutSummary summary) =>
    '${fanoutGroupFallbackName(summary)} ×${_groupThousands(summary.count)}';

/// [n] in decimal with a comma between each group of three digits.
String _groupThousands(int n) {
  final digits = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}
