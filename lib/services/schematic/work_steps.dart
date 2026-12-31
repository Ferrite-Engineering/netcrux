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

/// A module with some of its cells replaced, the cells copied only when
/// the first is: a module none of whose cells is replaced is [result] as it
/// is, so whatever is built from it does not change.
final class CellPatch {
  /// Starts from [module]'s cells.
  CellPatch(this._module);

  final Module _module;
  Map<String, Cell>? _cells;

  /// Replaces the cell named [name] with [cell].
  void replace(String name, Cell cell) =>
      (_cells ??= Map<String, Cell>.of(_module.cells))[name] = cell;

  /// The module with every replacement made, or the module itself when
  /// there was none.
  Module get result {
    final cells = _cells;
    return cells == null ? _module : _module.copyWith(cells: cells);
  }
}
