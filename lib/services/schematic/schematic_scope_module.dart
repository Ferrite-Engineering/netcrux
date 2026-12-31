// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The netlist shims each re-export the whole model, `Cell` included.
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/services/schematic/declared_cell_ports.dart';
import 'package:netcrux/services/schematic/work_steps.dart';

/// The module the schematic draws and lays out for [module] of [model]:
/// the cells it hides ([isHiddenFromSchematic]) left out, then every
/// remaining cell's declared-but-unconnected ports added
/// ([withDeclaredCellPorts]), then, in a scope that connects no supply pin
/// of its cell libraries, the unconnected supply pins taken away again
/// ([withoutUnconnectedSupplyPins]).
///
/// The graph builder and the layout both take their module from here, so
/// every cell the canvas draws has a place in the layout and the layout
/// places nothing the canvas does not draw. The hidden cells stay in the
/// netlist model, so search still finds them and the Inspector still
/// describes them.
Module schematicScopeModule(
  NetlistModel model,
  Module module, {
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
}) {
  final result = WorkStepResult<Module>();
  drainWorkSteps(
    schematicScopeModuleSteps(model, module, result, liberty: liberty),
  );
  return result.value;
}

/// [schematicScopeModule] as a step generator: the same module, left in
/// [result] by the last step, each step handling about [kWorkStepItems]
/// cells ([drainWorkSteps]).
Iterable<void> schematicScopeModuleSteps(
  NetlistModel model,
  Module module,
  WorkStepResult<Module> result, {
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
}) sync* {
  final shown = WorkStepResult<Module>();
  yield* withoutHiddenCellsSteps(module, shown);
  final declared = WorkStepResult<Module>();
  yield* withDeclaredCellPortsSteps(model, shown.value, declared);
  yield* withoutUnconnectedSupplyPinsSteps(
    declared.value,
    liberty,
    result,
    scope: module,
  );
}

/// Whether any cell of [module] connects one of the power or ground pins
/// ([LibertyCellSymbol.isSupplyPin]) its cell library declares to a net or a
/// constant.
///
/// A netlist after place and route, or one written for power-aware
/// simulation, wires its supplies; one straight out of synthesis does not.
bool scopeConnectsSupplyPins(Module module, LibertyCellSymbols liberty) {
  if (liberty.isEmpty) return false;
  final cells = module.cells.values.iterator;
  while (true) {
    final found = _findSupplyConnection(cells, liberty);
    if (found != null) return found;
  }
}

/// Whether one of up to [kWorkStepItems] more [cells] connects a supply
/// pin: true when one does, false once [cells] is exhausted without one,
/// null when more remain.
bool? _findSupplyConnection(
  Iterator<Cell> cells,
  LibertyCellSymbols liberty,
) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!cells.moveNext()) return false;
    final cell = cells.current;
    final library = liberty[cell.type];
    if (library == null) continue;
    for (final entry in cell.connections.entries) {
      if (entry.value.isNotEmpty && library.isSupplyPin(entry.key)) {
        return true;
      }
    }
  }
  return null;
}

/// [module] without the unconnected power and ground pins of its
/// cell-library cells, when no cell of [scope] (by default [module] itself)
/// connects any supply pin ([scopeConnectsSupplyPins]); otherwise [module]
/// unchanged.
///
/// A synthesized netlist leaves every cell's supplies to place and route,
/// and drawn, each cell carries four unconnected pins on sky130. Once any
/// instance of the scope is wired to a supply, every supply pin is drawn,
/// connected or not, so a missing connection stays in sight. Signal pins
/// are never taken away, and neither is a supply pin that is connected.
/// [module] itself is returned when nothing is taken away, so the ELK
/// input of a design without such pins does not change.
Module withoutUnconnectedSupplyPins(
  Module module,
  LibertyCellSymbols liberty, {
  Module? scope,
}) {
  final result = WorkStepResult<Module>();
  drainWorkSteps(
    withoutUnconnectedSupplyPinsSteps(module, liberty, result, scope: scope),
  );
  return result.value;
}

/// [withoutUnconnectedSupplyPins] as a step generator: the same module,
/// left in [result] by the last step ([drainWorkSteps]).
Iterable<void> withoutUnconnectedSupplyPinsSteps(
  Module module,
  LibertyCellSymbols liberty,
  WorkStepResult<Module> result, {
  Module? scope,
}) sync* {
  if (liberty.isEmpty) {
    result.value = module;
    return;
  }
  final scan = (scope ?? module).cells.values.iterator;
  while (true) {
    final found = _findSupplyConnection(scan, liberty);
    if (found == null) {
      yield null;
      continue;
    }
    if (found) {
      result.value = module;
      return;
    }
    break;
  }
  final patch = CellPatch(module);
  final cells = module.cells.entries.iterator;
  while (_hideUnconnectedSupplyPins(cells, liberty, patch)) {
    yield null;
  }
  yield* patch.resultSteps(result);
}

/// Takes the unconnected supply pins off up to [kWorkStepItems] more
/// [cells] into [patch]; false once [cells] is exhausted.
bool _hideUnconnectedSupplyPins(
  Iterator<MapEntry<String, Cell>> cells,
  LibertyCellSymbols liberty,
  CellPatch patch,
) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!cells.moveNext()) return false;
    final entry = cells.current;
    final cell = entry.value;
    final library = liberty[cell.type];
    if (library == null) continue;
    bool hidden(String pin, List<BitRef> bits) =>
        bits.isEmpty && library.isSupplyPin(pin);
    if (!cell.connections.entries.any((e) => hidden(e.key, e.value))) {
      continue;
    }
    final connections = <String, List<BitRef>>{
      for (final pin in cell.connections.entries)
        if (!hidden(pin.key, pin.value)) pin.key: pin.value,
    };
    patch.replace(
      entry.key,
      cell.copyWith(
        connections: connections,
        portDirections: <String, PortDirection>{
          for (final direction in cell.portDirections.entries)
            if (connections.containsKey(direction.key) ||
                !library.isSupplyPin(direction.key))
              direction.key: direction.value,
        },
      ),
    );
  }
  return true;
}

/// Whether the schematic leaves [cell] out.
///
/// A memory-initialisation cell (`$meminit`, `$meminit_v2`) records the
/// initial contents of a memory, not hardware the memory is wired to: a
/// register file carries one per initialised word, and drawn they read as
/// a loose grid of unconnected boxes beside the logic. A cell whose every
/// connected bit is a constant is left out for the same reason: no wire
/// reaches it, so it has no place in the drawing. A cell with no connected
/// bits at all is kept, since nothing says what it is.
bool isHiddenFromSchematic(Cell cell) {
  if (cell.type == r'$meminit' || cell.type == r'$meminit_v2') return true;
  var anyBit = false;
  for (final bits in cell.connections.values) {
    for (final bit in bits) {
      if (bit is! ConstantBit) return false;
      anyBit = true;
    }
  }
  return anyBit;
}

/// [module] without the cells [isHiddenFromSchematic] leaves out, or
/// [module] itself when it has none, so the ELK input of a design without
/// such cells does not change.
Module withoutHiddenCells(Module module) {
  final result = WorkStepResult<Module>();
  drainWorkSteps(withoutHiddenCellsSteps(module, result));
  return result.value;
}

/// [withoutHiddenCells] as a step generator: the same module, left in
/// [result] by the last step ([drainWorkSteps]).
Iterable<void> withoutHiddenCellsSteps(
  Module module,
  WorkStepResult<Module> result,
) sync* {
  final scan = module.cells.values.iterator;
  while (true) {
    final found = _findHiddenCell(scan);
    if (found == null) {
      yield null;
      continue;
    }
    if (!found) {
      result.value = module;
      return;
    }
    break;
  }
  final shown = <String, Cell>{};
  final cells = module.cells.entries.iterator;
  while (_keepShownCells(cells, shown)) {
    yield null;
  }
  result.value = module.copyWith(cells: shown);
}

/// Whether one of up to [kWorkStepItems] more [cells] is hidden: true when
/// one is, false once [cells] is exhausted without one, null when more
/// remain.
bool? _findHiddenCell(Iterator<Cell> cells) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!cells.moveNext()) return false;
    if (isHiddenFromSchematic(cells.current)) return true;
  }
  return null;
}

/// Copies those of up to [kWorkStepItems] more [cells] the schematic shows
/// into [shown]; false once [cells] is exhausted.
bool _keepShownCells(
  Iterator<MapEntry<String, Cell>> cells,
  Map<String, Cell> shown,
) {
  for (var n = 0; n < kWorkStepItems; n++) {
    if (!cells.moveNext()) return false;
    final entry = cells.current;
    if (!isHiddenFromSchematic(entry.value)) shown[entry.key] = entry.value;
  }
  return true;
}
