// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/schematic/cone_frame_metrics.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/fanout_summary_plan.dart';

/// One scope's part of a cone that crosses module boundaries, for
/// [buildElkConeLayoutInput]: what to build from the scope ([module],
/// [only]) and how to rename and nest it.
@immutable
class ElkConeScope {
  /// Creates a scope's part.
  const ElkConeScope({
    required this.module,
    required this.only,
    required this.cellPrefix,
    required this.edgePrefix,
    this.portPrefix = '',
    this.frameId,
    this.frameTitle = '',
    this.framePins = const <String>{},
    this.frameInstances = const <String>{},
    this.netIds = const <int, int>{},
  });

  /// The scope's module, as the schematic draws it (`schematicScopeModule`).
  final Module module;

  /// The scope's cells (leaf cells and the submodule instances drawn as
  /// frames), boundary ports and wires in the cone, by the scope's own ids.
  final ElkSubgraph only;

  /// Put before each cell id (and so each pin id) of the scope: empty for
  /// the cone's own scope, `<canonical path>.` for any other.
  final String cellPrefix;

  /// Put before each wire id of the scope: empty for the cone's own scope,
  /// `@<canonical path>/` for any other.
  final String edgePrefix;

  /// Put after `port:` in each boundary port id of the outermost scope:
  /// empty when it is the cone's own scope, `@<canonical path>/` when the
  /// cone climbed above its own scope. Empty for every other scope, whose
  /// ports are pins on its frame.
  final String portPrefix;

  /// The drawn id of the frame the scope is drawn in, or null for the
  /// outermost scope, drawn at the root.
  final String? frameId;

  /// The frame's title, `<instance> (<module>)`.
  final String frameTitle;

  /// The names of the scope's boundary ports drawn as pins on its frame.
  final Set<String> framePins;

  /// The scope's submodule instances drawn as frames, by cell id.
  final Set<String> frameInstances;

  /// The net id each of the scope's nets is drawn with, by its id in the
  /// scope's module, for every net with a drawn wire: empty for the cone's
  /// own scope (empty [edgePrefix]), whose nets keep their ids; the negative
  /// id the drawing gave each (scope, net) for any other.
  final Map<int, int> netIds;

  /// The id net [netId] of the scope is drawn with. Throws
  /// [LayoutException] for a net of another scope the drawing gave no id,
  /// which a summary box would otherwise draw under the wrong net.
  int drawnNetId(int netId) {
    if (edgePrefix.isEmpty) return netId;
    final drawn = netIds[netId];
    if (drawn == null) {
      throw LayoutException(
        'the cone gave no drawn id to net $netId of a module it crossed into',
      );
    }
    return drawn;
  }
}

/// The marker the input puts on the two halves of a wire that only passes
/// through a frame, and on the point between them.
const String _viaIn = '#in';
const String _viaOut = '#out';
const String _viaNode = '#via';

/// The ELK input of a cone that crosses module boundaries (netcrux#104).
///
/// Each of [scopes] (outer scopes before the scopes inside them; the first is
/// the outermost) is built as the walk in one scope builds its cone
/// ([buildElkLayoutParts] with its `only`, selector banks not folded), then
/// renamed by its prefixes and nested: the outermost scope's cells, boundary
/// ports and wires at the root, every other scope's inside the node of the
/// submodule instance it is drawn in. That node becomes a frame: a compound
/// node with an inside title, only the pins the cone uses on its edge
/// (`<frame>:<port>`; inputs west, outputs east, as on the instance), and
/// room inside its edge for the pins' names ([ConeFrameMetrics]). A wire of
/// a scope that ends at one of the scope's boundary ports ends at that pin.
///
/// The root lays out with `elk.hierarchyHandling: INCLUDE_CHILDREN`, so wires
/// are routed across frame edges. A wire from one pin of a frame to another
/// (a module the signal only passes through) is drawn through a 2 by 2 point
/// inside the frame, as two wires (`<wire>#in`, `<wire>#out`) that
/// [parseElkConeLayout] joins again: given directly, the engine routes such a
/// wire around the outside of the frame.
///
/// With [fanout] enabled, each scope's part is built with summary boxes:
/// which nets are too wide is decided on the whole scope, as in a cone of
/// one scope, and each such net's stack is renamed into drawn form with the
/// scope's cells ([buildElkConeLayoutParts]). With it off (the default) such
/// a net stays unrouted and the input is what it was before boxes reached
/// these cones.
///
/// Numbers are written as integers, so the text is the same on every
/// platform, and the same scopes give the same bytes.
Map<String, Object?> buildElkConeLayoutInput(
  List<ElkConeScope> scopes, {
  CellSymbolGeometries symbols = CellSymbolGeometries.none,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
}) => buildElkConeLayoutParts(
  scopes,
  symbols: symbols,
  liberty: liberty,
  fanout: fanout,
).input;

/// [buildElkConeLayoutInput]'s input, and the summary-box stacks in it in
/// drawn form, which `expandFanoutStacks` places after [parseElkConeLayout].
///
/// A stack of the cone's own scope keeps its net's id; a stack of another
/// scope takes the negative id the drawing gave that (scope, net)
/// ([ElkConeScope.drawnNetId]), so its node (`fanout:<id>`), pin, wire and
/// boxes are unique across the scopes, and each box's wire
/// (`e_<id>_fanout<i>`) is a wire of the net the drawing gave the scope's
/// net, lit and dashed with it. Its driver and sinks are the drawn pins (a
/// cell's pin after the scope's cell prefix, a boundary port the pin on the
/// scope's frame or the outermost scope's drawn port), and the wires it
/// stands for the drawn wires, so a row of its list names the sink in its
/// own scope (`ConeViewExtent.place`).
({Map<String, Object?> input, List<FanoutStack> fanouts})
buildElkConeLayoutParts(
  List<ElkConeScope> scopes, {
  CellSymbolGeometries symbols = CellSymbolGeometries.none,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
}) {
  final rootChildren = <Map<String, Object?>>[];
  final rootEdges = <Map<String, Object?>>[];
  final frames = <String, Map<String, Object?>>{};
  final drawnStacks = <FanoutStack>[];
  var cellCount = 0;

  for (final scope in scopes) {
    final (:input, banks: _, :fanouts) = buildElkLayoutParts(
      scope.module,
      symbols: symbols,
      liberty: liberty,
      only: scope.only,
      fanout: fanout,
      foldSelectorBanks: false,
    );
    final stackNodeIds = <String>{for (final stack in fanouts) stack.nodeId};
    final stackWireIds = <String>{for (final stack in fanouts) stack.wireId};
    final frameId = scope.frameId;
    final List<Map<String, Object?>> children;
    final List<Map<String, Object?>> edges;
    if (frameId == null) {
      children = rootChildren;
      edges = rootEdges;
    } else {
      final frame = frames[frameId];
      if (frame == null) {
        throw LayoutException(
          'the cone has no frame $frameId for a module it crossed into',
        );
      }
      _makeFrame(frame, scope);
      children = frame['children']! as List<Map<String, Object?>>;
      edges = frame['edges']! as List<Map<String, Object?>>;
    }

    for (final child
        in (input['children']! as List<Object?>).cast<Map<String, Object?>>()) {
      final id = child['id']! as String;
      if (id.startsWith('port:')) {
        // Only the outermost scope keeps boundary ports; every other
        // scope's are the pins on its frame.
        if (frameId == null) {
          children.add(
            scope.portPrefix.isEmpty
                ? child
                : <String, Object?>{
                    ...child,
                    'id': 'port:${scope.portPrefix}${id.substring(5)}',
                  },
          );
        }
        continue;
      }
      // A summary-box stack goes in below, renamed into drawn form.
      if (stackNodeIds.contains(id)) continue;
      cellCount++;
      final drawn = '${scope.cellPrefix}$id';
      final ports = (child['ports'] as List<Object?>?)
          ?.cast<Map<String, Object?>>();
      final node = <String, Object?>{
        ...child,
        'id': drawn,
        if (ports != null)
          'ports': <Map<String, Object?>>[
            for (final port in ports)
              <String, Object?>{
                ...port,
                'id': '${scope.cellPrefix}${port['id']! as String}',
              },
          ],
      };
      if (scope.frameInstances.contains(id)) frames[drawn] = node;
      children.add(node);
    }

    String pin(String pinId) {
      if (!pinId.startsWith('port:')) return '${scope.cellPrefix}$pinId';
      return frameId == null
          ? 'port:${scope.portPrefix}${pinId.substring(5)}'
          : '$frameId:${pinId.substring(5)}';
    }

    for (final edge
        in (input['edges']! as List<Object?>).cast<Map<String, Object?>>()) {
      if (stackWireIds.contains(edge['id'])) continue;
      final id = '${scope.edgePrefix}${edge['id']! as String}';
      final source = (edge['sources']! as List<Object?>).single! as String;
      final target = (edge['targets']! as List<Object?>).single! as String;
      if (frameId != null &&
          source.startsWith('port:') &&
          target.startsWith('port:')) {
        final via = '$id$_viaNode';
        children.add(<String, Object?>{'id': via, 'width': 2, 'height': 2});
        edges
          ..add(<String, Object?>{
            'id': '$id$_viaIn',
            'sources': <String>[pin(source)],
            'targets': <String>[via],
          })
          ..add(<String, Object?>{
            'id': '$id$_viaOut',
            'sources': <String>[via],
            'targets': <String>[pin(target)],
          });
        continue;
      }
      edges.add(<String, Object?>{
        'id': id,
        'sources': <String>[pin(source)],
        'targets': <String>[pin(target)],
      });
    }

    // Each summary-box stack of the scope, in drawn form, laid out with the
    // scope's cells (in its frame, for a scope drawn in one).
    for (final stack in fanouts) {
      final netId = scope.drawnNetId(stack.netId);
      final driver = pin(stack.driverPortId);
      final drawn = FanoutStack(
        netId: netId,
        driverPortId: driver,
        summaries: <FanoutSummary>[
          for (final summary in stack.summaries)
            FanoutSummary(
              netId: netId,
              index: summary.index,
              driverPortId: driver,
              groupBy: summary.groupBy,
              groupKey: summary.groupKey,
              sinkPortIds: List<String>.unmodifiable(<String>[
                for (final sink in summary.sinkPortIds) pin(sink),
              ]),
              edgeIds: List<String>.unmodifiable(<String>[
                for (final edge in summary.edgeIds) '${scope.edgePrefix}$edge',
              ]),
            ),
        ],
      );
      drawnStacks.add(drawn);
      children.add(drawn.elkNode());
      edges.add(drawn.elkEdge());
    }
  }

  const largeScopeCellThreshold = 500;
  final input = <String, Object?>{
    'id': 'root',
    'layoutOptions': <String, Object?>{
      'elk.algorithm': 'layered',
      'elk.direction': 'RIGHT',
      'elk.hierarchyHandling': 'INCLUDE_CHILDREN',
      'elk.spacing.nodeNode': '20',
      'elk.layered.spacing.nodeNodeBetweenLayers': '30',
      if (cellCount > largeScopeCellThreshold) ...<String, Object?>{
        'elk.layered.thoroughness': '1',
        'elk.layered.cycleBreaking.strategy': 'DEPTH_FIRST',
      },
    },
    'children': rootChildren,
    'edges': rootEdges,
  };
  return (
    input: input,
    fanouts: List<FanoutStack>.unmodifiable(drawnStacks),
  );
}

/// Turns the submodule instance's node [node] into the frame [scope] is
/// drawn in: its title, the pins the cone uses, room for their names, and
/// empty lists for the scope's nodes and wires.
void _makeFrame(Map<String, Object?> node, ElkConeScope scope) {
  final ports = (node['ports'] as List<Object?>? ?? const <Object?>[])
      .cast<Map<String, Object?>>()
      .where((port) {
        final id = port['id']! as String;
        return scope.framePins.contains(id.substring(id.lastIndexOf(':') + 1));
      })
      .toList();
  var west = 0.0;
  var east = 0.0;
  for (final port in ports) {
    final id = port['id']! as String;
    final width = ConeFrameMetrics.pinLabelWidthFor(
      id.substring(id.lastIndexOf(':') + 1),
    );
    final side =
        (port['layoutOptions'] as Map<String, Object?>?)?['elk.port.side'];
    if (side == 'EAST') {
      if (width > east) east = width;
    } else if (side == 'WEST') {
      if (width > west) west = width;
    }
  }
  const pad = ConeFrameMetrics.padding;
  final top = (pad + ConeFrameMetrics.titleHeight).ceil();
  node
    ..['ports'] = ports
    ..['labels'] = <Map<String, Object?>>[
      <String, Object?>{
        'text': scope.frameTitle,
        'width': ConeFrameMetrics.titleWidthFor(scope.frameTitle).ceil(),
        'height': ConeFrameMetrics.titleHeight.ceil(),
      },
    ]
    ..['layoutOptions'] = <String, Object?>{
      'elk.portConstraints': 'FIXED_SIDE',
      'elk.nodeLabels.placement': '[INSIDE, H_LEFT, V_TOP]',
      'elk.padding':
          '[top=$top,left=${(pad + west).ceil()},'
          'bottom=${pad.ceil()},right=${(pad + east).ceil()}]',
    }
    ..['children'] = <Map<String, Object?>>[]
    ..['edges'] = <Map<String, Object?>>[];
}

/// The engine's result for a [buildElkConeLayoutInput] input as one flat
/// layout in root coordinates: every cell, boundary port and frame a node
/// (a frame's node carries its pins), every wire one route.
///
/// In the result a node's position is relative to the node that holds it,
/// and a wire's points to the node whose `edges` list holds it (which the
/// engine may change from the input's): both are moved to root coordinates.
/// The two halves of a wire through a frame are joined under the wire's id,
/// and the point between them is dropped. Throws [LayoutException] when the
/// result is not a JSON object.
NetlistLayout parseElkConeLayout(String resultJson) {
  final decoded = jsonDecode(resultJson);
  if (decoded is! Map<String, Object?>) {
    throw const LayoutException(
      'the layout engine returned a non-object layout result',
    );
  }
  final nodes = <NodePosition>[];
  final edges = <EdgeRoute>[];
  final halves = <String, EdgeRoute>{};

  void walk(Map<String, Object?> container, double ox, double oy) {
    for (final raw in container['edges'] as List<Object?>? ?? const []) {
      if (raw is! Map<String, Object?>) continue;
      final route = EdgeRoute.fromJson(raw);
      final moved = route.copyWith(
        points: <LayoutPoint>[
          for (final p in route.points) LayoutPoint(p.x + ox, p.y + oy),
        ],
      );
      if (moved.id.endsWith(_viaIn) || moved.id.endsWith(_viaOut)) {
        halves[moved.id] = moved;
      } else {
        edges.add(moved);
      }
    }
    for (final raw in container['children'] as List<Object?>? ?? const []) {
      if (raw is! Map<String, Object?>) continue;
      final node = NodePosition.fromJson(raw);
      final bounds = node.bounds;
      final x = bounds.x + ox;
      final y = bounds.y + oy;
      if (!node.id.endsWith(_viaNode)) {
        nodes.add(
          node.copyWith(
            bounds: BoundingBox(
              x: x,
              y: y,
              width: bounds.width,
              height: bounds.height,
            ),
          ),
        );
      }
      walk(raw, x, y);
    }
  }

  walk(decoded, 0, 0);
  for (final entry in halves.entries) {
    if (!entry.key.endsWith(_viaIn)) continue;
    final id = entry.key.substring(0, entry.key.length - _viaIn.length);
    final out = halves['$id$_viaOut'];
    final first = entry.value;
    edges.add(
      EdgeRoute(
        id: id,
        points: <LayoutPoint>[...first.points, ...?out?.points],
        sourceNodeId: first.sourceNodeId,
        targetNodeId: out?.targetNodeId,
        sourcePortId: first.sourcePortId,
        targetPortId: out?.targetPortId,
      ),
    );
  }
  return NetlistLayout(
    nodes: nodes,
    edges: edges,
    bounds: BoundingBox.fromJson(decoded),
  );
}
