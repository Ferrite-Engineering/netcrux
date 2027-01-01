// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';
import 'package:netcrux/services/schematic/work_steps.dart';

/// The point-to-point edges of one Yosys net in a scope.
@immutable
class NetEdges {
  /// Creates the edge group of net [netId].
  const NetEdges({required this.netId, required this.edges});

  /// The Yosys net id.
  final int netId;

  /// Every de-duplicated driver × sink pair of the net, in a stable order,
  /// each with the id `netEdgeId` gives it.
  final List<SchematicEdge> edges;
}

/// Enumerates the wires of [module], one [NetEdges] per net that has at
/// least one driver and one sink.
///
/// The one edge list both the schematic graph (`SchematicGraphBuilder`)
/// and the layout input (`buildElkInput`) are built from, so a wire has the
/// same id on the canvas, in the inspector, in a trace and in the routes.
/// The layout leaves some nets unrouted; it filters whole groups out of this
/// list and never renumbers what remains.
///
/// A driver is a cell output or a module input port; everything else (a
/// cell input, inout or pin with no recorded direction, a module output or
/// inout port) is a sink. A net with no driver but an inout on it, such as a
/// power net that only connects an inout supply port to cells' power pins,
/// is drawn from that inout: the first module inout port on the net, or else
/// the first inout cell pin. Without it such a net drew no wire at all. Attachments are de-duplicated per net, since Yosys
/// lists a pin once per bit and a bus can carry one net on several bits, and
/// a pin is never paired with itself. Nets keep the order their first
/// attachment appears in (cells, then module ports); drivers and sinks keep
/// theirs within a net.
///
/// With [onlyNetIds], only those nets are enumerated: a net's edges depend on
/// nothing but its own attachments, so each comes out exactly as in the full
/// enumeration, with the same ids, without allocating the rest of the scope.
/// With [skipHiddenCells], a cell [isHiddenFromSchematic] leaves out takes no
/// part, as when the module is the one the schematic draws; the full
/// enumeration is given that module already.
List<NetEdges> enumerateNetEdges(
  Module module, {
  Set<int>? onlyNetIds,
  bool skipHiddenCells = false,
}) {
  final result = WorkStepResult<List<NetEdges>>();
  drainWorkSteps(
    enumerateNetEdgesSteps(
      module,
      result,
      onlyNetIds: onlyNetIds,
      skipHiddenCells: skipHiddenCells,
    ),
  );
  return result.value;
}

/// [enumerateNetEdges] as a step generator: the same groups, in the same
/// order and with the same ids, left in [result] by the last step. Each
/// step handles about [kWorkStepItems] cells, module ports or nets, so a
/// caller that runs the steps with the event loop free between them never
/// blocks it for the whole scope ([drainWorkSteps] runs them in one piece).
Iterable<void> enumerateNetEdgesSteps(
  Module module,
  WorkStepResult<List<NetEdges>> result, {
  Set<int>? onlyNetIds,
  bool skipHiddenCells = false,
}) sync* {
  final attachmentsByNetId = <int, _NetAttachments>{};
  final cells = module.cells.values.iterator;
  while (_attachCells(cells, attachmentsByNetId, onlyNetIds, skipHiddenCells)) {
    yield null;
  }
  final ports = module.ports.values.iterator;
  while (_attachPorts(ports, attachmentsByNetId, onlyNetIds)) {
    yield null;
  }
  final groups = <NetEdges>[];
  final nets = attachmentsByNetId.entries.iterator;
  while (_groupNets(nets, groups)) {
    yield null;
  }
  result.value = groups;
}

/// The whole-module enumerations made so far, by module identity: what a
/// scope's schematic graph is built from and its layout input then reads
/// again, and what each cone view of the scope reads again, so none of them
/// walks the scope's cells a second time. A module is never changed after it
/// is made, so its enumeration never goes stale, and it lives exactly as long
/// as its module does.
final Expando<List<NetEdges>> _wholeModuleGroups = Expando<List<NetEdges>>(
  'whole-module net edges',
);

/// [enumerateNetEdgesSteps] over the whole of [module] (no `onlyNetIds`, no
/// `skipHiddenCells`), remembered for [module]'s identity: the first call
/// runs the steps, every later call leaves the same groups in [result] with no
/// step at all.
Iterable<void> enumerateWholeModuleNetEdgesSteps(
  Module module,
  WorkStepResult<List<NetEdges>> result,
) sync* {
  final known = _wholeModuleGroups[module];
  if (known != null) {
    result.value = known;
    return;
  }
  wholeModuleNetEdgeWalks++;
  final fresh = WorkStepResult<List<NetEdges>>();
  yield* enumerateNetEdgesSteps(module, fresh);
  result.value = _wholeModuleGroups[module] = fresh.value;
}

/// How many whole-module enumerations this isolate has run rather than
/// remembered: the test seam that shows a layout input or a graph was built
/// from the remembered groups, not from a second walk of the cells.
@visibleForTesting
int wholeModuleNetEdgeWalks = 0;

/// Records the attachments of up to [kWorkStepItems] more of [cells];
/// false once [cells] is exhausted.
bool _attachCells(
  Iterator<Cell> cells,
  Map<int, _NetAttachments> attachmentsByNetId,
  Set<int>? onlyNetIds,
  bool skipHiddenCells,
) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!cells.moveNext()) return false;
    final cell = cells.current;
    if (skipHiddenCells && isHiddenFromSchematic(cell)) continue;
    for (final entry in cell.connections.entries) {
      final direction = cell.portDirections[entry.key] ?? PortDirection.input;
      final isDriver = direction == PortDirection.output;
      String? portId;
      for (final bit in entry.value) {
        if (bit is! NetBit) continue;
        if (onlyNetIds != null && !onlyNetIds.contains(bit.netId)) continue;
        portId ??= '${cell.name}:${entry.key}';
        attachmentsByNetId
            .putIfAbsent(bit.netId, _NetAttachments.new)
            .add(
              portId,
              isDriver: isDriver,
              isInoutPin: direction == PortDirection.inout,
            );
      }
    }
  }
  return true;
}

/// Records the attachments of up to [kWorkStepItems] more of the module's
/// [ports]; false once [ports] is exhausted.
bool _attachPorts(
  Iterator<Port> ports,
  Map<int, _NetAttachments> attachmentsByNetId,
  Set<int>? onlyNetIds,
) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!ports.moveNext()) return false;
    final port = ports.current;
    final isDriver = port.direction == PortDirection.input;
    final portId = 'port:${port.name}';
    for (final bit in port.bits) {
      if (bit is! NetBit) continue;
      if (onlyNetIds != null && !onlyNetIds.contains(bit.netId)) continue;
      attachmentsByNetId
          .putIfAbsent(bit.netId, _NetAttachments.new)
          .add(
            portId,
            isDriver: isDriver,
            isInoutPort: port.direction == PortDirection.inout,
          );
    }
  }
  return true;
}

/// Adds the edge group of each of up to [kWorkStepItems] more [nets] that
/// has a driver and a sink to [groups]; false once [nets] is exhausted.
bool _groupNets(
  Iterator<MapEntry<int, _NetAttachments>> nets,
  List<NetEdges> groups,
) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!nets.moveNext()) return false;
    final netId = nets.current.key;
    final attachments = nets.current.value;
    final edges = <SchematicEdge>[];
    final drivers = attachments.drivers.isNotEmpty
        ? attachments.drivers
        : <String>{?attachments.standInDriver};
    for (final driver in drivers) {
      for (final sink in attachments.sinks) {
        if (driver == sink) continue;
        edges.add(
          SchematicEdge(
            id: netEdgeId(netId, edges.length),
            sourcePortId: driver,
            targetPortId: sink,
            netId: netId,
          ),
        );
      }
    }
    if (edges.isNotEmpty) {
      groups.add(NetEdges(netId: netId, edges: List.unmodifiable(edges)));
    }
  }
  return true;
}

/// The distinct driver and sink pins on one net, in first-seen order.
class _NetAttachments {
  // Linked sets: de-duplicated, insertion-ordered.
  final Set<String> drivers = <String>{};
  final Set<String> sinks = <String>{};
  String? _firstInoutPort;
  String? _firstInoutPin;

  /// What a net with no driver is drawn from: its first module inout port,
  /// or else its first inout cell pin, or null when it has neither.
  String? get standInDriver => _firstInoutPort ?? _firstInoutPin;

  void add(
    String portId, {
    required bool isDriver,
    bool isInoutPort = false,
    bool isInoutPin = false,
  }) {
    (isDriver ? drivers : sinks).add(portId);
    if (isInoutPort) _firstInoutPort ??= portId;
    if (isInoutPin) _firstInoutPin ??= portId;
  }
}
