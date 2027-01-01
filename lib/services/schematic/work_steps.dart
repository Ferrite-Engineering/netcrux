// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// Work over a whole scope written once and run two ways: drained in one
/// piece by a synchronous entry point, or a step at a time with the event
/// loop free between steps (web, which has no isolates to move the work
/// to). A step generator yields between units of work of about
/// [kWorkStepItems] items and leaves its result in a [WorkStepResult].
library;

import 'package:netcrux/domain/models/netlist/module.dart';

/// How many cells, ports, nets or edge groups one step of a step generator
/// handles before it yields: small enough that a step of any of them stays
/// well under a frame, large enough that draining the steps in one piece
/// costs nothing measurable over a plain loop.
const int kWorkStepItems = 512;

/// The result a step generator leaves once its last step has run.
final class WorkStepResult<T> {
  /// Holds no value until the generator's last step sets [value].
  WorkStepResult();

  /// The result. Reading it before the generator has finished throws.
  late T value;
}

/// Runs every step of [steps] in one piece.
void drainWorkSteps(Iterable<void> steps) {
  final iterator = steps.iterator;
  while (iterator.moveNext()) {}
}

/// A module with some of its cells replaced. The replacements are kept
/// apart until the result is asked for, and the patched module's cells are
/// then written in steps ([resultSteps]), so no single step copies the
/// whole scope.
final class CellPatch {
  /// Starts from [module]'s cells.
  CellPatch(this._module);

  final Module _module;
  final Map<String, Cell> _replaced = <String, Cell>{};

  /// Replaces the cell named [name], one of the module's, with [cell].
  void replace(String name, Cell cell) => _replaced[name] = cell;

  /// Leaves in [result] the module with every replacement made, every cell
  /// in its order, each step writing about [kWorkStepItems] cells; or the
  /// module itself when there was none, so whatever is built from it does
  /// not change.
  Iterable<void> resultSteps(WorkStepResult<Module> result) sync* {
    if (_replaced.isEmpty) {
      result.value = _module;
      return;
    }
    final cells = <String, Cell>{};
    final entries = _module.cells.entries.iterator;
    while (_copyCells(entries, cells)) {
      yield null;
    }
    result.value = _module.copyWith(cells: cells);
  }

  /// Copies up to [kWorkStepItems] more of the module's [entries] into
  /// [into], each replaced one replaced; false once [entries] is exhausted.
  bool _copyCells(
    Iterator<MapEntry<String, Cell>> entries,
    Map<String, Cell> into,
  ) {
    for (var n = 0; n < kWorkStepItems; n++) {
      if (!entries.moveNext()) return false;
      final entry = entries.current;
      into[entry.key] = _replaced[entry.key] ?? entry.value;
    }
    return true;
  }
}
