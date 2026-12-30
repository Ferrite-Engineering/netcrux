// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/services/layout/elk_layout_core.dart'
    show LayoutException;
import 'package:netcrux/services/layout/fanout_pin_role.dart';

// A clock, reset or enable net reaches hundreds or thousands of sinks
// (picorv32's clk about 1,600). Routed wire by wire it ballooned the layout,
// so such a net used to be left unrouted entirely and drawn as an implied
// global net: nothing on the canvas said where it went.
//
// With a limit (Settings, Engines, High fan-out nets; 32 by default) a net
// with more sinks than the limit routes its first sinks in natural name
// order, as any other net, and gathers the rest into summary boxes, one per
// group (cell type, submodule or pin role), such as "DFF ×812". The layout
// engine sees a net's boxes as one node, a stack, with one pin and one wire
// from the net's driver, so a net adds at most limit + 1 wires to the solve.
// After the solve [expandFanoutStacks] puts each box at its place in the
// stack and gives it a route: the engine's wire to the stack, then a trunk
// in the gap on the stack's west side, then into the box's pin. The boxes'
// sinks keep their cells and places; only their own wires are unrouted, and
// the net's wires are drawn dashed to say so.

final _log = Logger('netcrux.layout');

/// The width of a summary box.
const int fanoutSummaryBoxWidth = 120;

/// The height of a summary box.
const int fanoutSummaryBoxHeight = 24;

/// The gap between two boxes of a stack.
const int fanoutSummaryBoxGap = 8;

/// The gap on a stack's west side, which carries the trunk of its wires.
const int fanoutSummaryWestGap = 16;

/// The size of a port in the layout, as `buildElkInput` makes ports.
const int _portSize = 4;

/// One high-fanout net's summary boxes, laid out as one node (see the
/// comment at the top of this file).
@immutable
class FanoutStack {
  /// Creates the stack of [summaries], all of net [netId] and driven by
  /// [driverPortId].
  const FanoutStack({
    required this.netId,
    required this.driverPortId,
    required this.summaries,
  });

  /// The Yosys net id.
  final int netId;

  /// The pin or module port that drives the net.
  final String driverPortId;

  /// The boxes, top to bottom.
  final List<FanoutSummary> summaries;

  /// The stack's node id in the layout input.
  String get nodeId => 'fanout:$netId';

  /// The stack node's one pin, on its west face.
  String get inputPortId => '$nodeId:in';

  /// The one wire the layout engine routes for the stack.
  String get wireId => '$nodeId:wire';

  /// The stack node's width: the west gap, then a box.
  int get width => fanoutSummaryWestGap + fanoutSummaryBoxWidth;

  /// The stack node's height: every box, with a gap between two.
  int get height =>
      summaries.length * fanoutSummaryBoxHeight +
      (summaries.length - 1) * fanoutSummaryBoxGap;

  /// The ELK node that stands for the stack. Its label names each box's
  /// grouping, group and count, so two stacks the engine would place the
  /// same but whose boxes differ have different inputs, and different cache
  /// keys.
  Map<String, Object?> elkNode() => <String, Object?>{
    'id': nodeId,
    'width': width,
    'height': height,
    'labels': <Map<String, Object?>>[
      <String, Object?>{
        'text': <String>[
          for (final s in summaries)
            '${s.groupBy.name}:${s.groupKey} ${s.count}',
        ].join('|'),
      },
    ],
    'ports': <Map<String, Object?>>[
      <String, Object?>{
        'id': inputPortId,
        'width': _portSize,
        'height': _portSize,
        'layoutOptions': const <String, Object?>{'elk.port.side': 'WEST'},
      },
    ],
    'layoutOptions': const <String, Object?>{
      'elk.portConstraints': 'FIXED_SIDE',
    },
  };

  /// The ELK edge from the net's driver to the stack.
  Map<String, Object?> elkEdge() => <String, Object?>{
    'id': wireId,
    'sources': <String>[driverPortId],
    'targets': <String>[inputPortId],
  };
}

/// What [planFanoutNet] decides for one net too wide to route whole: the
/// wires to route and the stack of boxes for the rest, or no stack when
/// the sinks left fit under the limit.
typedef FanoutNetPlan = ({List<SchematicEdge> routed, FanoutStack? stack});

/// Plans one net with more sinks than [options]' limit.
///
/// [edges] are the net's wires the layout holds (all of them for the whole
/// scope, the cone's for a cone view), in enumeration order. A sink whose
/// cell [excludedCells] names (a selector bank's, see `selector_bank.dart`)
/// takes no part: it is neither routed nor gathered, as before boxes
/// existed. Of the other sinks, the first [FanoutSummaryOptions.limit] in
/// natural name order ([compareNatural]) are routed with every wire that
/// reaches them; the rest are grouped by [FanoutSummaryOptions.groupBy]
/// ([fanoutGroupKeyOf]) into one box per group. Boxes are ordered by pin
/// role in [FanoutPinRole] order for that grouping, else by group key in
/// natural order; module ports come last.
///
/// [cells] gives each sink's cell by name, [liberty] the cell-library
/// descriptions the pin-role rule reads.
FanoutNetPlan planFanoutNet(
  int netId,
  List<SchematicEdge> edges, {
  required FanoutSummaryOptions options,
  required Map<String, Cell> cells,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  Set<String> excludedCells = const <String>{},
}) {
  final sinks = <String>{};
  for (final edge in edges) {
    final cellId = cellIdOfPinId(edge.targetPortId);
    if (cellId != null && excludedCells.contains(cellId)) continue;
    sinks.add(edge.targetPortId);
  }
  final ordered = sinks.toList()..sort(compareNatural);
  final limit = options.limit;
  if (edges.isEmpty || ordered.length <= limit) {
    return (
      routed: <SchematicEdge>[
        for (final edge in edges)
          if (sinks.contains(edge.targetPortId)) edge,
      ],
      stack: null,
    );
  }
  final drawn = ordered.take(limit).toSet();
  final hidden = ordered.skip(limit).toList();
  final groupOf = <String, String>{
    for (final sink in hidden)
      sink: fanoutGroupKeyOf(
        sink,
        options.groupBy,
        cells: cells,
        liberty: liberty,
      ),
  };
  // Groups in first-seen order of the naturally ordered sinks, so each
  // group's sinks stay in natural order.
  final members = <String, List<String>>{};
  for (final sink in hidden) {
    (members[groupOf[sink]!] ??= <String>[]).add(sink);
  }
  final keys = members.keys.toList()
    ..sort((a, b) {
      final aPorts = a == FanoutSummary.portsGroupKey;
      final bPorts = b == FanoutSummary.portsGroupKey;
      if (aPorts != bPorts) return aPorts ? 1 : -1;
      if (options.groupBy == FanoutGroupBy.pinRole) {
        return _roleIndex(a).compareTo(_roleIndex(b));
      }
      return compareNatural(a, b);
    });
  final hiddenEdges = <String, List<String>>{};
  for (final edge in edges) {
    final key = groupOf[edge.targetPortId];
    if (key == null) continue;
    (hiddenEdges[key] ??= <String>[]).add(edge.id);
  }
  final driver = edges.first.sourcePortId;
  return (
    routed: <SchematicEdge>[
      for (final edge in edges)
        if (drawn.contains(edge.targetPortId)) edge,
    ],
    stack: FanoutStack(
      netId: netId,
      driverPortId: driver,
      summaries: <FanoutSummary>[
        for (var i = 0; i < keys.length; i++)
          FanoutSummary(
            netId: netId,
            index: i,
            driverPortId: driver,
            groupBy: options.groupBy,
            groupKey: keys[i],
            sinkPortIds: List<String>.unmodifiable(members[keys[i]]!),
            edgeIds: List<String>.unmodifiable(hiddenEdges[keys[i]]!),
          ),
      ],
    ),
  );
}

int _roleIndex(String key) {
  for (final role in FanoutPinRole.values) {
    if (role.name == key) return role.index;
  }
  return FanoutPinRole.values.length;
}

/// The group a hidden sink [sinkPortId] (`<cell>:<port>` or `port:<name>`)
/// joins under [groupBy]: [FanoutSummary.portsGroupKey] for a module port;
/// otherwise the cell's type, the submodule it sits in
/// ([hierarchicalPrefixOf]), or its pin's [FanoutPinRole] name
/// ([fanoutPinRoleOf]). A pin whose cell [cells] lacks has an empty type
/// and the data role.
String fanoutGroupKeyOf(
  String sinkPortId,
  FanoutGroupBy groupBy, {
  required Map<String, Cell> cells,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
}) {
  final cellId = cellIdOfPinId(sinkPortId);
  if (cellId == null) return FanoutSummary.portsGroupKey;
  final portName = sinkPortId.substring(cellId.length + 1);
  final cell = cells[cellId];
  switch (groupBy) {
    case FanoutGroupBy.cellType:
      return cell?.type ?? '';
    case FanoutGroupBy.module:
      return hierarchicalPrefixOf(cellId);
    case FanoutGroupBy.pinRole:
      if (cell == null) return FanoutPinRole.data.name;
      return fanoutPinRoleOf(cell.type, portName, liberty: liberty).name;
  }
}

/// The submodule path a flattened cell name carries, or the empty string
/// for the scope's own cells.
///
/// Yosys's `flatten` names a cell two ways. A cell with a public name keeps
/// it behind the instance path: `u_core.u_alu.q_reg` gives `u_core.u_alu`
/// (everything before the last `.` that comes before any `$`, since a
/// generated name holds a source file name with a dot, `$and$alu.v:42$7`).
/// A cell with a generated name is written `$flatten` + each instance as
/// `\name.` + its local name: `$flatten\u_a.\u_s.$procdff$2` gives `u_a.u_s`
/// and `$flatten\u_b.$procdff$2` gives `u_b` (Yosys 0.70, `proc; flatten;
/// write_json`; flatten.cc's `concat_name`). A leading `\` (an escaped
/// Verilog name) is ignored.
String hierarchicalPrefixOf(String cellName) {
  const flatten = r'$flatten';
  if (cellName.startsWith(flatten)) {
    final path = cellName.substring(flatten.length);
    // The local name is the first segment that starts with `$`.
    final local = path.indexOf(r'.$');
    final end = local >= 0 ? local : path.lastIndexOf('.');
    if (end <= 0) return '';
    return path
        .substring(0, end)
        .split(r'.\')
        .map((s) => s.startsWith(r'\') ? s.substring(1) : s)
        .join('.');
  }
  var head = cellName.startsWith(r'\') ? cellName.substring(1) : cellName;
  final dollar = head.indexOf(r'$');
  if (dollar >= 0) head = head.substring(0, dollar);
  final dot = head.lastIndexOf('.');
  return dot <= 0 ? '' : head.substring(0, dot);
}

/// Orders [a] and [b] the way a person reads numbered names: runs of digits
/// compare by value (`q2` before `q10`), everything else by code unit, and
/// two names equal by that rule fall back to plain string order (`q01`
/// before `q1`, since `0` sorts before `1`) so the order is total.
int compareNatural(String a, String b) {
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    final ca = a.codeUnitAt(i);
    final cb = b.codeUnitAt(j);
    if (_isDigit(ca) && _isDigit(cb)) {
      var ei = i;
      while (ei < a.length && _isDigit(a.codeUnitAt(ei))) {
        ei++;
      }
      var ej = j;
      while (ej < b.length && _isDigit(b.codeUnitAt(ej))) {
        ej++;
      }
      var si = i;
      while (si < ei && a.codeUnitAt(si) == 0x30) {
        si++;
      }
      var sj = j;
      while (sj < ej && b.codeUnitAt(sj) == 0x30) {
        sj++;
      }
      final byLength = (ei - si).compareTo(ej - sj);
      if (byLength != 0) return byLength;
      for (var k = 0; k < ei - si; k++) {
        final byDigit = a.codeUnitAt(si + k).compareTo(b.codeUnitAt(sj + k));
        if (byDigit != 0) return byDigit;
      }
      i = ei;
      j = ej;
      continue;
    }
    if (ca != cb) return ca.compareTo(cb);
    i++;
    j++;
  }
  final byRest = (a.length - i).compareTo(b.length - j);
  if (byRest != 0) return byRest;
  return a.compareTo(b);
}

bool _isDigit(int code) => code >= 0x30 && code <= 0x39;

/// [layout] with each of [stacks] drawn as its boxes: each box placed in
/// its stack with its pin, and given a route from the net's driver along
/// the wire the engine routed for the stack, down the trunk on the stack's
/// west side and into the box's pin, under [FanoutSummary.wireId]. The
/// boxes are listed as [NetlistLayout.fanoutSummaries]. [layout] itself
/// when [stacks] is empty.
///
/// Throws [LayoutException] when the engine's result lacks a stack's node,
/// since its boxes would then be missing from the drawing. A result that
/// lacks only a stack's wire is drawn with the boxes in place and no wires
/// into them, and the gap is logged.
NetlistLayout expandFanoutStacks(
  NetlistLayout layout,
  List<FanoutStack> stacks,
) {
  if (stacks.isEmpty) return layout;
  final byNode = {for (final stack in stacks) stack.nodeId: stack};
  final byWire = {for (final stack in stacks) stack.wireId: stack};
  final placed = <String, BoundingBox>{};
  final nodes = <NodePosition>[];
  for (final node in layout.nodes) {
    final stack = byNode[node.id];
    if (stack == null) {
      nodes.add(node);
      continue;
    }
    placed[stack.nodeId] = node.bounds;
    nodes.addAll(_placeBoxes(stack, node.bounds));
  }
  final edges = <EdgeRoute>[];
  final routed = <String>{};
  for (final edge in layout.edges) {
    final stack = byWire[edge.id];
    if (stack == null) {
      edges.add(edge);
      continue;
    }
    final box = placed[stack.nodeId];
    if (box == null) continue;
    routed.add(stack.nodeId);
    edges.addAll(_routeBoxes(stack, box, edge));
  }
  for (final stack in stacks) {
    if (!placed.containsKey(stack.nodeId)) {
      throw LayoutException(
        'the layout engine returned no place for the summary boxes of net '
        '${stack.netId}',
      );
    }
    if (!routed.contains(stack.nodeId)) {
      _log.warning(
        'The layout engine returned no route to the summary boxes of net '
        '${stack.netId}; they are drawn without a wire.',
      );
    }
  }
  return layout.copyWith(
    nodes: nodes,
    edges: edges,
    fanoutSummaries: <FanoutSummary>[
      ...layout.fanoutSummaries,
      for (final stack in stacks) ...stack.summaries,
    ],
  );
}

double _boxTop(BoundingBox stack, int index) =>
    stack.y + index * (fanoutSummaryBoxHeight + fanoutSummaryBoxGap);

List<NodePosition> _placeBoxes(FanoutStack stack, BoundingBox box) =>
    <NodePosition>[
      for (final summary in stack.summaries)
        NodePosition(
          id: summary.id,
          bounds: BoundingBox(
            x: box.x + fanoutSummaryWestGap,
            y: _boxTop(box, summary.index),
            width: fanoutSummaryBoxWidth.toDouble(),
            height: fanoutSummaryBoxHeight.toDouble(),
          ),
          ports: <String, BoundingBox>{
            summary.inputPortId: const BoundingBox(
              x: -_portSize * 1.0,
              y: (fanoutSummaryBoxHeight - _portSize) / 2,
              width: _portSize * 1.0,
              height: _portSize * 1.0,
            ),
          },
        ),
    ];

List<EdgeRoute> _routeBoxes(
  FanoutStack stack,
  BoundingBox box,
  EdgeRoute stackWire,
) {
  final trunkX = box.x + fanoutSummaryWestGap / 2;
  final incoming = stackWire.points;
  return <EdgeRoute>[
    for (final summary in stack.summaries)
      () {
        final centreY =
            _boxTop(box, summary.index) + fanoutSummaryBoxHeight / 2;
        final end = LayoutPoint(
          box.x + fanoutSummaryWestGap - _portSize,
          centreY,
        );
        final points = <LayoutPoint>[
          ...incoming,
          if (incoming.isNotEmpty) LayoutPoint(trunkX, incoming.last.y),
          LayoutPoint(trunkX, centreY),
          end,
        ];
        return EdgeRoute(id: summary.wireId, points: _withoutRepeats(points));
      }(),
  ];
}

List<LayoutPoint> _withoutRepeats(List<LayoutPoint> points) => <LayoutPoint>[
  for (var i = 0; i < points.length; i++)
    if (i == 0 || points[i] != points[i - 1]) points[i],
];
