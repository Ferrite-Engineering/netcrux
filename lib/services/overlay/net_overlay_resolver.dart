// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// Places the items of overlay files in a design: each item becomes marks on
/// the cells, pins, module ports or wires of one scope, or a reason it does
/// not resolve. Pure Dart, no Flutter: the app and `netcrux render` resolve
/// through this one function.
library;

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/net.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/services/links/netcrux_link_placement.dart';
import 'package:netcrux/services/remote/cxp/cxp_design_names.dart';
import 'package:netcrux/services/schematic/net_edge_enumeration.dart';
import 'package:netcrux/services/schematic/netlist_element_lookup.dart';

/// An overlay file as loaded: where it came from and what it says.
@immutable
class NetOverlaySource {
  /// A loaded file.
  const NetOverlaySource({required this.path, required this.document});

  /// The file's path, as given.
  final String path;

  /// Its contents.
  final NetOverlayDocument document;
}

/// One finding on an element: its severity and message, and the file's
/// `source`.
@immutable
class NetOverlayNote {
  /// A note.
  const NetOverlayNote({this.severity, this.message, this.source});

  /// How serious it is.
  final NetOverlaySeverity? severity;

  /// What it says.
  final String? message;

  /// What wrote it, when the file says.
  final String? source;

  @override
  bool operator ==(Object other) =>
      other is NetOverlayNote &&
      other.severity == severity &&
      other.message == message &&
      other.source == source;

  @override
  int get hashCode => Object.hash(severity, message, source);
}

/// How one element is marked: every item on it merged in order, a later
/// item's field replacing an earlier one's, the badge at the highest
/// severity, and every finding kept.
@immutable
class NetOverlayLook {
  /// A look.
  const NetOverlayLook({
    this.color,
    this.width,
    this.fill,
    this.label,
    this.severity,
    this.notes = const <NetOverlayNote>[],
  });

  /// The colour, 32-bit ARGB.
  final int? color;

  /// The stroke width.
  final double? width;

  /// A cell's tint, 32-bit ARGB.
  final int? fill;

  /// The tag drawn beside the element.
  final String? label;

  /// The highest severity of the items on the element.
  final NetOverlaySeverity? severity;

  /// The findings with a severity or a message, in order.
  final List<NetOverlayNote> notes;

  /// This look with [item] (from a file whose `source` is [source]) on top.
  NetOverlayLook merge(NetOverlayItem item, String? source) {
    final s = item.severity;
    return NetOverlayLook(
      color: item.color ?? color,
      width: item.width ?? width,
      fill: item.fill ?? fill,
      label: item.label ?? label,
      severity: s == null || (severity != null && severity!.index >= s.index)
          ? severity
          : s,
      notes: s == null && item.message == null
          ? notes
          : <NetOverlayNote>[
              ...notes,
              NetOverlayNote(
                severity: s,
                message: item.message,
                source: source,
              ),
            ],
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! NetOverlayLook) return false;
    if (other.color != color ||
        other.width != width ||
        other.fill != fill ||
        other.label != label ||
        other.severity != severity ||
        other.notes.length != notes.length) {
      return false;
    }
    for (var i = 0; i < notes.length; i++) {
      if (other.notes[i] != notes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(color, width, fill, label, severity, Object.hashAll(notes));
}

/// The marks on one scope's schematic, by the ids the schematic graph uses.
@immutable
class NetOverlayScopeMarks {
  /// Marks.
  const NetOverlayScopeMarks({
    this.cells = const <String, NetOverlayLook>{},
    this.pins = const <String, NetOverlayLook>{},
    this.ports = const <String, NetOverlayLook>{},
    this.nets = const <int, NetOverlayLook>{},
  });

  /// No marks.
  static const NetOverlayScopeMarks empty = NetOverlayScopeMarks();

  /// Marked cells, by cell id.
  final Map<String, NetOverlayLook> cells;

  /// Marked cell pins, by `<cell>:<pin>` id.
  final Map<String, NetOverlayLook> pins;

  /// Marked module ports, by `port:<name>` id.
  final Map<String, NetOverlayLook> ports;

  /// Marked wires, by the bit id ([EdgeRoute.netId]) they carry.
  final Map<int, NetOverlayLook> nets;

  /// Whether nothing is marked.
  bool get isEmpty =>
      cells.isEmpty && pins.isEmpty && ports.isEmpty && nets.isEmpty;
}

/// An item that marks nothing, and why.
@immutable
class NetOverlayUnresolved {
  /// An unresolved item.
  const NetOverlayUnresolved({
    required this.file,
    required this.item,
    required this.reason,
  });

  /// The file it is in.
  final String file;

  /// The item.
  final NetOverlayItem item;

  /// Why it marks nothing.
  final String reason;

  /// One line saying so: the item's number, target and line, and the
  /// reason.
  String get text =>
      'overlay item ${item.number} (${item.described}) at line '
      '${item.line}: $reason';
}

/// Every item of a set of overlay files placed in one design.
@immutable
class NetOverlayResolution {
  /// A resolution.
  const NetOverlayResolution({
    this.scopes = const <HierarchyNode, NetOverlayScopeMarks>{},
    this.unresolved = const <NetOverlayUnresolved>[],
    this.resolvedCount = 0,
  });

  /// Nothing loaded.
  static const NetOverlayResolution empty = NetOverlayResolution();

  /// The marks of each scope that has any.
  final Map<HierarchyNode, NetOverlayScopeMarks> scopes;

  /// The items that mark nothing, in file and item order.
  final List<NetOverlayUnresolved> unresolved;

  /// How many items resolved.
  final int resolvedCount;

  /// The marks on [scope]'s schematic.
  NetOverlayScopeMarks marksOf(HierarchyNode? scope) => scope == null
      ? NetOverlayScopeMarks.empty
      : scopes[scope] ?? NetOverlayScopeMarks.empty;
}

/// Places every item of [files], in order, in [model].
///
/// Names are read by the link rule ([findNetCruxLinkElement]): rooted at
/// the top module first, then from just below it, never the last segment
/// alone. An item written from below the top ([NetOverlayItem.fromTop]) is
/// read only that way. A bit is the index the source declares
/// ([Net.positionOf]). See `docs-site/docs/reference/overlay-format.md`.
NetOverlayResolution resolveNetOverlays(
  NetlistModel model,
  List<NetOverlaySource> files,
) {
  final builders = <HierarchyNode, _ScopeBuilder>{};
  final unresolved = <NetOverlayUnresolved>[];
  var resolved = 0;
  for (final file in files) {
    for (final item in file.document.items) {
      final placed = resolveNetOverlayItem(model, item);
      switch (placed) {
        case NetOverlayMiss(:final reason):
          unresolved.add(
            NetOverlayUnresolved(file: file.path, item: item, reason: reason),
          );
        case NetOverlayHit(:final scope, :final target):
          resolved++;
          final b = builders.putIfAbsent(scope, _ScopeBuilder.new);
          final source = file.document.source;
          switch (target) {
            case NetOverlayCellTarget(:final cellId):
              b.cells[cellId] = (b.cells[cellId] ?? const NetOverlayLook())
                  .merge(item, source);
            case NetOverlayPinTarget(:final pinId):
              b.pins[pinId] = (b.pins[pinId] ?? const NetOverlayLook()).merge(
                item,
                source,
              );
            case NetOverlayPortTarget(:final portId):
              b.ports[portId] = (b.ports[portId] ?? const NetOverlayLook())
                  .merge(item, source);
            case NetOverlayNetTarget(:final netIds):
              for (final id in netIds) {
                b.nets[id] = (b.nets[id] ?? const NetOverlayLook()).merge(
                  item,
                  source,
                );
              }
          }
      }
    }
  }
  return NetOverlayResolution(
    scopes: <HierarchyNode, NetOverlayScopeMarks>{
      for (final MapEntry(:key, :value) in builders.entries)
        key: NetOverlayScopeMarks(
          cells: Map<String, NetOverlayLook>.unmodifiable(value.cells),
          pins: Map<String, NetOverlayLook>.unmodifiable(value.pins),
          ports: Map<String, NetOverlayLook>.unmodifiable(value.ports),
          nets: Map<int, NetOverlayLook>.unmodifiable(value.nets),
        ),
    },
    unresolved: List<NetOverlayUnresolved>.unmodifiable(unresolved),
    resolvedCount: resolved,
  );
}

class _ScopeBuilder {
  final Map<String, NetOverlayLook> cells = <String, NetOverlayLook>{};
  final Map<String, NetOverlayLook> pins = <String, NetOverlayLook>{};
  final Map<String, NetOverlayLook> ports = <String, NetOverlayLook>{};
  final Map<int, NetOverlayLook> nets = <int, NetOverlayLook>{};
}

/// Where one item is.
sealed class NetOverlayPlacement {
  const NetOverlayPlacement();
}

/// The item marks [target] on [scope]'s schematic.
final class NetOverlayHit extends NetOverlayPlacement {
  /// A hit.
  const NetOverlayHit(this.scope, this.target);

  /// The scope.
  final HierarchyNode scope;

  /// What it marks there.
  final NetOverlayTarget target;
}

/// The item marks nothing, for [reason].
final class NetOverlayMiss extends NetOverlayPlacement {
  /// A miss.
  const NetOverlayMiss(this.reason);

  /// Why.
  final String reason;
}

/// The element an item marks.
sealed class NetOverlayTarget {
  const NetOverlayTarget();
}

/// A cell.
final class NetOverlayCellTarget extends NetOverlayTarget {
  /// A cell.
  const NetOverlayCellTarget(this.cellId);

  /// Its id.
  final String cellId;
}

/// A pin of a cell.
final class NetOverlayPinTarget extends NetOverlayTarget {
  /// A pin.
  const NetOverlayPinTarget(this.cellId, this.pin);

  /// The cell.
  final String cellId;

  /// The pin's name.
  final String pin;

  /// The `<cell>:<pin>` id.
  String get pinId => '$cellId:$pin';
}

/// A port of the scope's module, drawn as a boundary port.
final class NetOverlayPortTarget extends NetOverlayTarget {
  /// A port.
  const NetOverlayPortTarget(this.port);

  /// The port's name.
  final String port;

  /// The `port:<name>` id.
  String get portId => 'port:$port';
}

/// The wires carrying some bits.
final class NetOverlayNetTarget extends NetOverlayTarget {
  /// Bits.
  const NetOverlayNetTarget(this.netIds);

  /// The bit ids.
  final Set<int> netIds;
}

/// A name read in one scope.
typedef _Scoped = ({HierarchyNode scope, Module module, String leaf});

/// The readings of [path]: rooted at the top first, then from just below
/// it ([findNetCruxLinkElement]'s order); only the second for an item
/// written from below the top.
List<_Scoped> _readings(
  NetlistModel model,
  String path, {
  bool fromTop = false,
}) {
  final top = model.topModule?.name;
  final candidates = <String>[
    if (!fromTop) path,
    if (top != null && (fromTop || !path.startsWith('$top.'))) '$top.$path',
  ];
  return <_Scoped>[
    for (final candidate in candidates)
      if (scopeOfHierarchicalName(model, candidate) case final scoped?)
        if (scoped.scope.resolve(model) case final module?)
          (scope: scoped.scope, module: module, leaf: scoped.leaf),
  ];
}

/// Where [item] is in [model], or why it is nowhere.
NetOverlayPlacement resolveNetOverlayItem(
  NetlistModel model,
  NetOverlayItem item,
) {
  final unreadable = item.unreadable;
  if (unreadable != null) return NetOverlayMiss(unreadable);
  return switch (item.kind) {
    NetOverlayKind.cell => _cell(model, item),
    NetOverlayKind.pin => _pin(model, item),
    NetOverlayKind.net => _net(model, item),
  };
}

NetOverlayPlacement _cell(NetlistModel model, NetOverlayItem item) {
  final readings = _readings(model, item.path, fromTop: item.fromTop);
  for (final r in readings) {
    if (schematicDrawsCell(r.module, r.leaf)) {
      return NetOverlayHit(r.scope, NetOverlayCellTarget(r.leaf));
    }
  }
  for (final r in readings) {
    if (r.module.cells.containsKey(r.leaf)) {
      return NetOverlayMiss(
        'the cell ${r.scope.canonicalPath(model)}.${r.leaf} is not drawn on '
        'the schematic',
      );
    }
  }
  return NetOverlayMiss('the design has no cell ${item.path}');
}

/// A pin `<cell path>.<pin>` of a drawn cell, as (scope, cell, pin).
({HierarchyNode scope, Module module, String cellId, String pin})? _cellPin(
  NetlistModel model,
  String path, {
  required bool fromTop,
}) {
  final dot = path.lastIndexOf('.');
  if (dot <= 0 || dot == path.length - 1) return null;
  final pin = path.substring(dot + 1);
  for (final r in _readings(model, path.substring(0, dot), fromTop: fromTop)) {
    if (!schematicDrawsCell(r.module, r.leaf)) continue;
    if (!schematicDrawsCellPort(model, r.module, r.leaf, pin)) continue;
    return (scope: r.scope, module: r.module, cellId: r.leaf, pin: pin);
  }
  return null;
}

/// The declared range a pin's bits follow: the child module's port net when
/// the cell is an instance of a module of the design, else none (positions
/// from 0).
Net? _pinRange(NetlistModel model, Module module, String cellId, String pin) {
  final type = module.cells[cellId]?.type;
  return type == null ? null : model.modules[type]?.nets[pin];
}

/// Whether [bit] is a bit of a pin of [width] bits whose declared range is
/// [range]; a reason when it is not.
String? _pinBitRefusal(int bit, int width, Net? range, String where) {
  final position = range != null && range.width == width
      ? range.positionOf(bit)
      : (bit < width ? bit : null);
  if (position != null) return null;
  return 'bit $bit is outside $where (${width == 1 ? '1 bit' : '$width bits'})';
}

NetOverlayPlacement _pin(NetlistModel model, NetOverlayItem item) {
  final pin = _cellPin(model, item.path, fromTop: item.fromTop);
  final bit = item.bit;
  if (pin != null) {
    if (bit != null) {
      final width = pin.module.cells[pin.cellId]!.connections[pin.pin]?.length;
      final refusal = _pinBitRefusal(
        bit,
        width ?? 1,
        _pinRange(model, pin.module, pin.cellId, pin.pin),
        'the pin ${pin.cellId}.${pin.pin}',
      );
      if (refusal != null) return NetOverlayMiss(refusal);
    }
    return NetOverlayHit(pin.scope, NetOverlayPinTarget(pin.cellId, pin.pin));
  }
  for (final r in _readings(model, item.path, fromTop: item.fromTop)) {
    if (!schematicDrawsBoundaryPort(r.module, r.leaf)) continue;
    if (bit != null) {
      final net = r.module.nets[r.leaf];
      final width = r.module.ports[r.leaf]?.width ?? net?.width ?? 1;
      final refusal = _pinBitRefusal(
        bit,
        width,
        net,
        'the port ${r.scope.canonicalPath(model)}.${r.leaf}',
      );
      if (refusal != null) return NetOverlayMiss(refusal);
    }
    return NetOverlayHit(r.scope, NetOverlayPortTarget(r.leaf));
  }
  return NetOverlayMiss('the design has no drawn pin or port ${item.path}');
}

/// A trailing numeric bit select or slice: `[3]`, `[7:4]`.
final RegExp _select = RegExp(r'\[(\d+)(?::(\d+))?\]$');

NetOverlayPlacement _net(NetlistModel model, NetOverlayItem item) {
  NetOverlayMiss? first;
  for (final r in _readings(model, item.path, fromTop: item.fromTop)) {
    var net = r.module.nets[r.leaf];
    List<int>? indices;
    if (net == null) {
      final match = _select.firstMatch(r.leaf);
      if (match == null) continue;
      net = r.module.nets[r.leaf.substring(0, match.start)];
      if (net == null) continue;
      final a = int.parse(match[1]!);
      final b = match[2] == null ? a : int.parse(match[2]!);
      indices = <int>[
        for (var i = a < b ? a : b; i <= (a < b ? b : a); i++) i,
      ];
    }
    final scopePath = '${r.scope.canonicalPath(model)}.${net.name}';
    if (item.bit != null) {
      if (indices != null) {
        first ??= const NetOverlayMiss(
          'the bit is named twice, in the path and in "bit"',
        );
        continue;
      }
      indices = <int>[item.bit!];
    }
    final positions = <int>[];
    for (final index in indices ?? const <int>[]) {
      final position = net.positionOf(index);
      if (position == null) {
        first ??= NetOverlayMiss(
          'bit $index is outside $scopePath${net.declaredRange}',
        );
        positions.clear();
        break;
      }
      positions.add(position);
    }
    if (indices != null && positions.isEmpty) continue;
    final bits = <int>{
      for (final (i, b) in net.bits.indexed)
        if (b is NetBit && (indices == null || positions.contains(i))) b.netId,
    };
    final placed = _drawnBits(r.scope, r.module, bits, scopePath);
    if (placed is NetOverlayHit) return placed;
    first ??= placed as NetOverlayMiss;
  }
  if (first != null) return first;
  // No net of that name: the net a pin `<cell>.<pin>` carries.
  final pin = _cellPin(model, item.path, fromTop: item.fromTop);
  if (pin != null) {
    final connected =
        pin.module.cells[pin.cellId]!.connections[pin.pin] ?? const <BitRef>[];
    var chosen = connected;
    final bit = item.bit;
    if (bit != null) {
      final range = _pinRange(model, pin.module, pin.cellId, pin.pin);
      final refusal = _pinBitRefusal(
        bit,
        connected.length,
        range,
        'the pin ${pin.cellId}.${pin.pin}',
      );
      if (refusal != null) return NetOverlayMiss(refusal);
      final position = range != null && range.width == connected.length
          ? range.positionOf(bit)!
          : bit;
      chosen = <BitRef>[connected[position]];
    }
    return _drawnBits(pin.scope, pin.module, <int>{
      for (final b in chosen)
        if (b is NetBit) b.netId,
    }, '${pin.cellId}.${pin.pin}');
  }
  return NetOverlayMiss('the design has no net ${item.path}');
}

/// [bits] of [module], when the schematic draws a wire for any of them.
NetOverlayPlacement _drawnBits(
  HierarchyNode scope,
  Module module,
  Set<int> bits,
  String what,
) {
  if (bits.isEmpty) {
    return NetOverlayMiss('$what carries only constants');
  }
  final drawn = enumerateNetEdges(
    module,
    onlyNetIds: bits,
    skipHiddenCells: true,
  ).any((group) => group.edges.isNotEmpty);
  if (!drawn) {
    return NetOverlayMiss('no wire of $what is drawn on the schematic');
  }
  return NetOverlayHit(scope, NetOverlayNetTarget(Set<int>.unmodifiable(bits)));
}
