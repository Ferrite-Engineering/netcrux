// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/pin_tie.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/services/schematic/declared_cell_ports.dart';
import 'package:netcrux/services/schematic/net_edge_enumeration.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';
import 'package:netcrux/services/schematic/work_steps.dart';

/// A scope as the schematic draws it ([SchematicGraphBuilder.scope]).
@immutable
class SchematicScope {
  /// Pairs a scope's [graph] with the [module] it is drawn from.
  const SchematicScope({required this.graph, required this.module});

  /// What the canvas paints.
  final SchematicGraph graph;

  /// The module [graph] is drawn from and the layout lays out
  /// ([schematicScopeModule]): the scope's own module when nothing in it is
  /// hidden or added.
  final Module module;
}

/// Derives a renderable [SchematicGraph] for the scope addressed by a
/// [HierarchyNode] in a [NetlistModel].
///
/// Pure function — no caching, no I/O, no isolate boundary. The
/// laid-out graph provider has `ElkLayoutPrep` run it in steps between
/// frames ([scopeSteps]) for a large scope. The service is a no-state class
/// only so it can be swapped out via Riverpod for diagnostic
/// instrumentation or alternative cell-kind taxonomies later.
///
/// The builder *only* walks one scope. It does not descend into child
/// instances — the schematic canvas paints whatever is at the current
/// scope, and push-in / pop-out re-runs the builder against the new
/// scope. No recursive descent keeps the per-scope graph small enough
/// that the layout engine can lay it out interactively.
class SchematicGraphBuilder {
  /// Creates a builder. Stateless — instances with the same [liberty] are
  /// interchangeable.
  const SchematicGraphBuilder({this.liberty = LibertyCellSymbols.none});

  /// How the design's cell-library cells are drawn: a cell whose type has
  /// an entry, and no built-in symbol of its own, takes the entry's symbol,
  /// its clock pins are marked, and its power and ground pins go on the top
  /// and bottom faces, where the layout puts them (`buildElkInput`). In a
  /// scope that connects no supply pin, the unconnected ones are not drawn
  /// ([schematicScopeModule]).
  final LibertyCellSymbols liberty;

  /// How many whole-scope graphs [build], [scope] and [scopeSteps] have
  /// built in this isolate. A test reads it before and after an action to
  /// assert the action built none: building walks every cell of the scope,
  /// which a scope held back for its size must not pay for a lookup.
  @visibleForTesting
  static int buildCount = 0;

  /// Builds a [SchematicGraph] for the [node] inside [model]. Returns
  /// [SchematicGraph.empty] when the node fails to resolve (e.g. the
  /// model was replaced).
  ///
  /// Every port a cell's module or Yosys primitive declares is drawn, the
  /// unconnected ones included, and the cells [isHiddenFromSchematic]
  /// leaves out are not drawn ([schematicScopeModule]); the layout pipeline
  /// lays out the same module, so each cell and pin has a place.
  SchematicGraph build(NetlistModel model, HierarchyNode node) {
    final resolved = node.resolve(model);
    if (resolved == null) {
      buildCount++;
      return SchematicGraph.empty;
    }
    return scope(model, resolved).graph;
  }

  /// The scope [module] of [model] as the schematic draws it: its graph, as
  /// [build] gives it, and the module the graph is drawn from and the
  /// layout lays out ([schematicScopeModule]).
  ///
  /// Of [model] only the port lists of its modules are read (to draw a
  /// cell's unconnected ports), so a model holding nothing else gives the
  /// same scope.
  SchematicScope scope(NetlistModel model, Module module) {
    final result = WorkStepResult<SchematicScope>();
    drainWorkSteps(scopeSteps(model, module, result));
    return result.value;
  }

  /// [scope] as a step generator: the same graph and module, left in
  /// [result] by the last step. Each step handles about [kWorkStepItems]
  /// cells, ports or nets, the derivation of the module included
  /// ([schematicScopeModuleSteps]), so a caller that runs the steps with
  /// the event loop free between them never blocks it for the whole scope.
  Iterable<void> scopeSteps(
    NetlistModel model,
    Module scope,
    WorkStepResult<SchematicScope> result,
  ) sync* {
    buildCount++;
    final derived = WorkStepResult<Module>();
    yield* schematicScopeModuleSteps(model, scope, derived, liberty: liberty);
    final module = derived.value;
    yield null;
    final driven = <int>{};
    final drivers = module.cells.values.iterator;
    while (_addDrivenCellNets(drivers, driven)) {
      yield null;
    }
    _addDrivenPortNets(module, driven);
    final initByNet = initValuesByNetId(module);
    yield null;

    final cells = <SchematicCell>[];
    final drawn = module.cells.values.iterator;
    while (_addCells(drawn, cells, driven, initByNet)) {
      yield null;
    }

    final boundaryPorts = <SchematicBoundaryPort>[
      for (final entry in module.ports.entries)
        SchematicBoundaryPort(
          id: 'port:${entry.value.name}',
          name: entry.value.name,
          direction: entry.value.direction,
          width: entry.value.bits.length,
        ),
    ];

    // The shared enumeration `buildElkInput` lays out, so every routed
    // edge carries the id the graph gives the same wire.
    final groups = WorkStepResult<List<NetEdges>>();
    yield* enumerateNetEdgesSteps(module, groups);
    final edges = <SchematicEdge>[];
    final wires = groups.value.iterator;
    while (_addEdges(wires, edges)) {
      yield null;
    }

    result.value = SchematicScope(
      graph: SchematicGraph(
        moduleName: module.name,
        cells: cells,
        boundaryPorts: boundaryPorts,
        edges: edges,
      ),
      module: module,
    );
  }

  /// Adds the drawn cell of each of up to [kWorkStepItems] more [cells];
  /// false once [cells] is exhausted.
  bool _addCells(
    Iterator<Cell> cells,
    List<SchematicCell> into,
    Set<int> driven,
    Map<int, String> initByNet,
  ) {
    for (var n = 0; n < kWorkStepItems; n++) {
      if (!cells.moveNext()) return false;
      into.add(_schematicCell(cells.current, driven, initByNet));
    }
    return true;
  }

  /// Adds the edges of up to [kWorkStepItems] more net [groups]; false once
  /// [groups] is exhausted.
  static bool _addEdges(Iterator<NetEdges> groups, List<SchematicEdge> into) {
    for (var n = 0; n < kWorkStepItems; n++) {
      if (!groups.moveNext()) return false;
      into.addAll(groups.current.edges);
    }
    return true;
  }

  /// The cell [cellId] of [module] described as [build] would draw it, the
  /// cells [build] leaves out included, or `null` when [module] has no such
  /// cell.
  ///
  /// A cell the schematic hides ([isHiddenFromSchematic]) is still in the
  /// netlist, and search still selects it; the Inspector describes it from
  /// here, since the graph has no entry for it.
  SchematicCell? cellOf(NetlistModel model, Module module, String cellId) {
    final cell = module.cells[cellId];
    if (cell == null) return null;
    // Only this cell needs its declared ports added, so the module is not
    // copied to patch the others.
    final patched = withDeclaredCellPorts(
      model,
      module.copyWith(cells: <String, Cell>{cellId: cell}),
    ).cells[cellId]!;
    // The tables below walk every cell of the module, and the Inspector asks
    // for one cell after another in the same scope: a scope of hundreds of
    // thousands of cells walked on every selection stalls the window. They
    // are kept for as long as the module is.
    final tables = _cellTables[module] ??= (
      driven: drivenNetIds(module),
      init: initValuesByNetId(module),
    );
    return _schematicCell(patched, tables.driven, tables.init);
  }

  static final Expando<({Set<int> driven, Map<int, String> init})> _cellTables =
      Expando<({Set<int> driven, Map<int, String> init})>('cellOfTables');

  SchematicCell _schematicCell(
    Cell cell,
    Set<int> driven,
    Map<int, String> initByNet,
  ) {
    final ports = <SchematicPort>[];
    final builtIn = cellKindFromYosysType(cell.type);
    final library = builtIn == CellKind.generic ? liberty[cell.type] : null;
    // Yosys keeps `connections` in declaration order via LinkedHashMap; that
    // order is the source of truth for the renderer's pin layout. We split
    // sides by direction so the symbol painter doesn't have to guess.
    for (final portEntry in cell.connections.entries) {
      // Yosys may omit `port_directions` for known primitives: fall back
      // to "input" so we don't lose the pin entirely.
      final direction =
          cell.portDirections[portEntry.key] ?? PortDirection.input;
      final supply = library?.supplyFace(portEntry.key);
      ports.add(
        SchematicPort(
          id: '${cell.name}:${portEntry.key}',
          name: portEntry.key,
          direction: direction,
          side: switch (supply) {
            'NORTH' => SchematicPortSide.north,
            'SOUTH' => SchematicPortSide.south,
            _ => _sideForDirection(direction),
          },
          tie: pinTieFor(
            portEntry.value,
            direction: direction,
            drivenNets: driven,
          ),
          clock: library?.clockPins.contains(portEntry.key) ?? false,
        ),
      );
    }
    return SchematicCell(
      id: cell.name,
      kind: library?.kind ?? builtIn,
      type: cell.type,
      ports: ports,
      initValue: _initValueFor(cell, initByNet),
    );
  }

  /// The net ids something in [module] drives: every bit of a cell output
  /// or inout, and of a module input or inout port. A net outside this set
  /// that a cell input reads is undriven in the scope.
  @visibleForTesting
  static Set<int> drivenNetIds(Module module) {
    final driven = <int>{};
    final cells = module.cells.values.iterator;
    while (_addDrivenCellNets(cells, driven)) {}
    _addDrivenPortNets(module, driven);
    return driven;
  }

  /// Adds the nets the outputs and inouts of up to [kWorkStepItems] more
  /// [cells] drive to [driven]; false once [cells] is exhausted.
  static bool _addDrivenCellNets(Iterator<Cell> cells, Set<int> driven) {
    for (var n = 0; n < kWorkStepItems; n++) {
      if (!cells.moveNext()) return false;
      final cell = cells.current;
      for (final entry in cell.connections.entries) {
        final direction = cell.portDirections[entry.key];
        if (direction == PortDirection.output ||
            direction == PortDirection.inout) {
          _addNetBits(entry.value, driven);
        }
      }
    }
    return true;
  }

  /// Adds the nets [module]'s input and inout ports drive to [driven].
  static void _addDrivenPortNets(Module module, Set<int> driven) {
    for (final port in module.ports.values) {
      if (port.direction != PortDirection.output) {
        _addNetBits(port.bits, driven);
      }
    }
  }

  static void _addNetBits(Iterable<BitRef> bits, Set<int> into) {
    for (final bit in bits) {
      if (bit is NetBit) into.add(bit.netId);
    }
  }

  /// The `init` attribute of every net in [module] that carries one, keyed
  /// by each net id among its bits. Yosys records a register's initial
  /// value on the wire its output drives, not on the cell.
  @visibleForTesting
  static Map<int, String> initValuesByNetId(Module module) {
    final byNet = <int, String>{};
    for (final net in module.nets.values) {
      final init = net.attributes['init'];
      if (init == null) continue;
      for (final bit in net.bits) {
        if (bit is NetBit) byNet.putIfAbsent(bit.netId, () => init);
      }
    }
    return byNet;
  }

  /// The init value of the first net [cell]'s outputs drive that carries
  /// one, or `null`.
  static String? _initValueFor(Cell cell, Map<int, String> initByNet) {
    if (initByNet.isEmpty) return null;
    for (final entry in cell.connections.entries) {
      if (cell.portDirections[entry.key] != PortDirection.output) continue;
      for (final bit in entry.value) {
        if (bit is! NetBit) continue;
        final init = initByNet[bit.netId];
        if (init != null) return init;
      }
    }
    return null;
  }

  /// What a pin with [bits] and [direction] is tied to, given the
  /// [drivenNets] of its scope.
  ///
  /// No bits is [PinTie.unconnected]. An input with any bit on a net
  /// outside [drivenNets] is [PinTie.undriven], whatever its other bits
  /// are. Otherwise a pin whose every bit is a constant is
  /// [PinTie.constant], and anything else is [PinTie.net]. An output or
  /// inout is never undriven: it is a driver, and an inout's other driver
  /// may sit outside the scope.
  @visibleForTesting
  static PinTie pinTieFor(
    List<BitRef> bits, {
    required PortDirection direction,
    required Set<int> drivenNets,
  }) {
    if (bits.isEmpty) return PinTie.unconnected;
    if (direction == PortDirection.input &&
        bits.any((b) => b is NetBit && !drivenNets.contains(b.netId))) {
      return PinTie.undriven;
    }
    final constants = <ConstantBit>[
      for (final bit in bits)
        if (bit is ConstantBit) bit,
    ];
    if (constants.length != bits.length) return PinTie.net;
    final first = constants.first;
    if (constants.every((b) => b == first)) {
      return PinTie.constant(first.toJson() as String);
    }
    return PinTie.constant(
      constants.reversed.map((b) => b.toJson() as String).join(),
    );
  }

  SchematicPortSide _sideForDirection(PortDirection direction) {
    switch (direction) {
      case PortDirection.input:
        return SchematicPortSide.west;
      case PortDirection.output:
        return SchematicPortSide.east;
      case PortDirection.inout:
        return SchematicPortSide.south;
    }
  }
}
