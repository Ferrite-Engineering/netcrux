// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/services/layout/elk_cone_input.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';

/// What the canvas draws for a cone that crossed module boundaries: one flat
/// [graph] under drawn ids, the [frames] of the modules it crossed into, the
/// [origins] of every drawn id of another scope, and the per-scope parts of
/// the layout input ([scopes], for `buildElkConeLayoutInput`, each with the
/// drawn net id of each of its nets, which its summary boxes take).
@immutable
class ConeDrawing {
  /// Creates a drawing.
  const ConeDrawing({
    required this.graph,
    required this.frames,
    required this.origins,
    required this.scopes,
  });

  /// The cells, boundary ports and wires drawn, under drawn ids.
  final SchematicGraph graph;

  /// The frames, outer frames first.
  final List<ConeFrame> frames;

  /// The origin of each drawn id that is not the cone's own scope's.
  final Map<String, ElementOrigin> origins;

  /// The layout input's parts, outermost scope first.
  final List<ElkConeScope> scopes;
}

/// The drawing of [cone], a cone that crossed module boundaries, over the
/// scope graphs [graphs] it was walked on. [moduleOf] gives each scope's
/// module as the schematic draws it (`schematicScopeModule`).
///
/// Ids (`docs/ARCHITECTURE.md` §6.6): the cone's own scope keeps its ids; a cell
/// of another scope `X` is `<X's canonical path>.<cell>`, its pins
/// `<cell>:<pin>` after it; a wire of `X` is `@<X's canonical path>/<wire>`
/// and carries a negative net id of its own, one per (scope, net); a frame is
/// the drawn id of its submodule instance, its pins `<frame>:<port>`; the
/// outermost scope's boundary ports keep `port:<name>` when it is the cone's
/// own scope, and are `port:@<its canonical path>/<name>` otherwise, so a
/// selection of an own port drawn as a frame pin never names one of them.
///
/// Drawn in each scope are its leaf cells in the cone, and every wire of the
/// scope whose two ends are drawn (a cone cell's pin, a frame pin, a
/// boundary port of the outermost scope), crossed by the walk or not, as
/// `coneSubgraph` does in one scope.
///
/// Returns null when a drawn id would name two things (a cell or port of the
/// cone's own scope literally named like one of another, or two scopes with
/// one canonical path, as instances `g.u` and `g` > `u` have), or when the
/// cone is
/// not one the walk can give (a scope whose parent it did not enter, a frame
/// whose instance the parent does not draw): the caller then draws the cone
/// in one scope, which can never be wrong.
ConeDrawing? coneDrawing(
  CrossingCone cone,
  ConeScopeGraphs graphs, {
  required Module? Function(HierarchyNode node) moduleOf,
}) {
  final model = graphs.model;
  final own = cone.scope;
  final outer = cone.outermost;
  // Outer scopes before the scopes inside them; equal depths in walk order.
  final order = cone.scopes.keys.toList();
  final rank = <HierarchyNode, int>{
    for (var i = 0; i < order.length; i++) order[i]: i,
  };
  order.sort((a, b) {
    final byDepth = a.depth.compareTo(b.depth);
    return byDepth != 0 ? byDepth : rank[a]!.compareTo(rank[b]!);
  });

  final canonical = <HierarchyNode, String>{
    for (final node in order) node: node.canonicalPath(model),
  };
  String cellPrefix(HierarchyNode node) =>
      node == own ? '' : '${canonical[node]}.';
  String edgePrefix(HierarchyNode node) =>
      node == own ? '' : '@${canonical[node]}/';
  // The outermost scope's boundary ports keep `port:<name>` when it is the
  // cone's own scope. When the cone climbed, they are `port:@<path>/<name>`:
  // the own scope's ports are then pins on its frame, and a selection of one
  // of them (`port:clk`, no origin) must never light a port of the same name
  // in the module above.
  String portPrefix(HierarchyNode node) =>
      node == own ? '' : '@${canonical[node]}/';
  final parents = <HierarchyNode, HierarchyNode>{};
  for (final node in order) {
    if (node == outer) continue;
    final parent = graphs.parentOf(node);
    if (parent == null || !cone.scopes.containsKey(parent)) return null;
    parents[node] = parent;
  }
  String frameIdOf(HierarchyNode node) =>
      '${cellPrefix(parents[node]!)}${node.path.last}';

  // The pins drawn in each scope.
  final present = <HierarchyNode, Set<String>>{};
  for (final node in order) {
    final members = cone.membersOf(node);
    final graph = graphs.graphOf(node);
    final pins = <String>{...members.boundaryPorts};
    for (final cell in graph.cells) {
      if (members.cells.contains(cell.id)) {
        for (final port in cell.ports) {
          pins.add(port.id);
        }
      }
    }
    for (final instance in members.frames) {
      final child = graphs.childOf(node, instance);
      if (child == null) return null;
      for (final port in cone.membersOf(child).boundaryPorts) {
        pins.add('$instance:${port.substring(5)}');
      }
    }
    present[node] = pins;
  }

  // Every drawn id is claimed once, in its kind's namespace: a clash (a
  // cell of the own scope literally named like a drawn id, or two scopes
  // with one canonical path, as instances `g.u` and `g` > `u` have) gives no
  // drawing rather than two elements under one id.
  final ownGraph = graphs.graphOf(own);
  final ownCellIds = <String>{for (final cell in ownGraph.cells) cell.id};
  final ownPortIds = <String>{
    for (final port in ownGraph.boundaryPorts) port.id,
  };
  final drawnIds = <String>{};
  bool claim(String id, {required bool foreign}) {
    if (foreign && ownCellIds.contains(id)) return false;
    return drawnIds.add(id);
  }

  final drawnPortIds = <String>{};
  bool claimPort(String id, {required bool foreign}) {
    if (foreign && ownPortIds.contains(id)) return false;
    return drawnPortIds.add(id);
  }

  final drawnEdgeIds = <String>{};

  final cells = <SchematicCell>[];
  final boundaryPorts = <SchematicBoundaryPort>[];
  final edges = <SchematicEdge>[];
  final frames = <ConeFrame>[];
  final origins = <String, ElementOrigin>{};
  final scopes = <ElkConeScope>[];
  final netIds = <(HierarchyNode, int), int>{};

  for (final node in order) {
    final members = cone.membersOf(node);
    final graph = graphs.graphOf(node);
    final module = moduleOf(node);
    if (module == null) return null;
    final foreign = node != own;
    final prefix = cellPrefix(node);
    final pins = present[node]!;
    String drawnPin(String pin) {
      if (!pin.startsWith('port:')) return '$prefix$pin';
      return node == outer
          ? 'port:${portPrefix(node)}${pin.substring(5)}'
          : '${frameIdOf(node)}:${pin.substring(5)}';
    }

    // The frame this scope is drawn in.
    String? frameId;
    if (node != outer) {
      frameId = frameIdOf(node);
      final parent = parents[node]!;
      final instance = node.path.last;
      if (!graphs.graphOf(parent).cells.any((c) => c.id == instance)) {
        return null;
      }
      if (!claim(frameId, foreign: parent != own)) return null;
      if (parent != own) {
        origins[frameId] = ElementOrigin(scope: parent, localId: instance);
      }
      frames.add(
        ConeFrame(
          id: frameId,
          instanceName: instance,
          moduleName: node.moduleName,
          scope: node,
          parentId: parent == outer ? null : frameIdOf(parent),
          pins: <SchematicPort>[
            for (final port in graph.boundaryPorts)
              if (members.boundaryPorts.contains(port.id))
                SchematicPort(
                  id: '$frameId:${port.name}',
                  name: port.name,
                  direction: port.direction,
                  side: switch (port.direction) {
                    PortDirection.input => SchematicPortSide.west,
                    PortDirection.output => SchematicPortSide.east,
                    PortDirection.inout => SchematicPortSide.south,
                  },
                ),
          ],
        ),
      );
    }

    for (final cell in graph.cells) {
      if (!members.cells.contains(cell.id)) continue;
      final drawn = '$prefix${cell.id}';
      if (!claim(drawn, foreign: foreign)) return null;
      if (foreign) {
        origins[drawn] = ElementOrigin(scope: node, localId: cell.id);
      }
      cells.add(
        foreign
            ? SchematicCell(
                id: drawn,
                kind: cell.kind,
                type: cell.type,
                label: cell.label ?? cell.id,
                initValue: cell.initValue,
                ports: <SchematicPort>[
                  for (final port in cell.ports)
                    SchematicPort(
                      id: '$prefix${port.id}',
                      name: port.name,
                      direction: port.direction,
                      side: port.side,
                      tie: port.tie,
                      clock: port.clock,
                    ),
                ],
              )
            : cell,
      );
    }

    if (node == outer) {
      for (final port in graph.boundaryPorts) {
        if (!members.boundaryPorts.contains(port.id)) continue;
        if (!foreign) {
          boundaryPorts.add(port);
          continue;
        }
        final drawn = drawnPin(port.id);
        if (!claimPort(drawn, foreign: true)) return null;
        origins[drawn] = ElementOrigin(scope: node, localId: port.id);
        boundaryPorts.add(
          SchematicBoundaryPort(
            id: drawn,
            name: port.name,
            direction: port.direction,
            width: port.width,
          ),
        );
      }
    }

    final edgeIds = <String>{};
    for (final edge in graph.edges) {
      if (!pins.contains(edge.sourcePortId) ||
          !pins.contains(edge.targetPortId)) {
        continue;
      }
      edgeIds.add(edge.id);
      if (!drawnEdgeIds.add('${edgePrefix(node)}${edge.id}')) return null;
      if (!foreign) {
        // The own scope's wires keep their ids and nets; drawn as a frame,
        // its boundary ports are the pins on the frame's edge.
        edges.add(
          node == outer
              ? edge
              : SchematicEdge(
                  id: edge.id,
                  sourcePortId: drawnPin(edge.sourcePortId),
                  targetPortId: drawnPin(edge.targetPortId),
                  netId: edge.netId,
                ),
        );
        continue;
      }
      final drawn = '${edgePrefix(node)}${edge.id}';
      final netId = netIds.putIfAbsent(
        (node, edge.netId),
        () => -(netIds.length + 1),
      );
      origins[drawn] = ElementOrigin(
        scope: node,
        localId: edge.id,
        localNetId: edge.netId,
      );
      edges.add(
        SchematicEdge(
          id: drawn,
          sourcePortId: drawnPin(edge.sourcePortId),
          targetPortId: drawnPin(edge.targetPortId),
          netId: netId,
        ),
      );
    }

    scopes.add(
      ElkConeScope(
        module: module,
        only: ElkSubgraph(
          cellIds: <String>{...members.cells, ...members.frames},
          boundaryPortIds: node == outer
              ? members.boundaryPorts
              : const <String>{},
          edgeIds: edgeIds,
        ),
        cellPrefix: prefix,
        edgePrefix: edgePrefix(node),
        portPrefix: node == outer ? portPrefix(node) : '',
        frameId: frameId,
        frameTitle: frameId == null
            ? ''
            : '${node.path.last} (${node.moduleName})',
        framePins: <String>{
          for (final port in members.boundaryPorts) port.substring(5),
        },
        frameInstances: members.frames,
        netIds: <int, int>{
          for (final MapEntry(key: (scope, net), :value) in netIds.entries)
            if (scope == node) net: value,
        },
      ),
    );
  }

  return ConeDrawing(
    graph: SchematicGraph(
      moduleName: graphs.graphOf(own).moduleName,
      cells: List<SchematicCell>.unmodifiable(cells),
      boundaryPorts: List<SchematicBoundaryPort>.unmodifiable(boundaryPorts),
      edges: List<SchematicEdge>.unmodifiable(edges),
    ),
    frames: List<ConeFrame>.unmodifiable(frames),
    origins: Map<String, ElementOrigin>.unmodifiable(origins),
    scopes: List<ElkConeScope>.unmodifiable(scopes),
  );
}
