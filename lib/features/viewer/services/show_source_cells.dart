// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/selection/selection.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/hierarchy/providers/scope_flash_notifier.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/services/remote/cxp/cxp_design_names.dart'
    show hierarchyPreOrder;
import 'package:netcrux/services/schematic/netlist_element_lookup.dart';
import 'package:netcrux/services/source_pane/source_range_lookup.dart';

/// How [showSourceCellsInSchematic] ended.
enum ShowSourceCellsOutcome {
  /// The cells were selected in [ShowSourceCellsResult.scope].
  shown,

  /// No design is loaded in the tab.
  noDesign,

  /// None of the cells is drawn in a scope of the design.
  nothingMaps,
}

/// What [showSourceCellsInSchematic] did.
@immutable
class ShowSourceCellsResult {
  /// Creates a result.
  const ShowSourceCellsResult(
    this.outcome, {
    this.selection = Selection.empty,
    this.scope,
    this.elsewhere = 0,
  });

  /// How it ended.
  final ShowSourceCellsOutcome outcome;

  /// The selection made: one cell element per shown cell, the first the
  /// primary. Empty unless [outcome] is [ShowSourceCellsOutcome.shown].
  final Selection selection;

  /// The scope the cells are shown in.
  final HierarchyNode? scope;

  /// How many of the drawn cells are in other modules, and so not shown.
  final int elsewhere;
}

/// Shows [cells], the cells a source line or range became
/// ([cellsInSourceRange]), on the schematic of [tab], the per-tab container:
/// the scope they are in is shown and every one of them is selected. The
/// caller frames the selection (Zoom to Selection), since only it knows
/// whether to wait for a layout.
///
/// The cells of one module are shown in one scope: the scope on screen when
/// its module has one of the cells, else the first instance in hierarchy
/// pre-order whose module has one. Cells the schematic does not draw
/// ([schematicDrawsCell]) are left out. Cells in other modules are counted
/// in [ShowSourceCellsResult.elsewhere], so the caller can say so.
///
/// Changes nothing unless the outcome is [ShowSourceCellsOutcome.shown].
/// [fromPeer] marks a selection a CXP peer asked for, so it is not sent
/// back out.
ShowSourceCellsResult showSourceCellsInSchematic(
  ProviderContainer tab,
  List<SourceRangeCell> cells, {
  bool fromPeer = false,
}) {
  final tree = tab.read(hierarchyTreeProvider);
  final model = tree.model;
  if (model == null) {
    return const ShowSourceCellsResult(ShowSourceCellsOutcome.noDesign);
  }
  final byModule = <String, List<String>>{};
  for (final ref in cells) {
    final module = model.modules[ref.module];
    if (module == null || !schematicDrawsCell(module, ref.cell)) continue;
    final list = byModule.putIfAbsent(ref.module, () => <String>[]);
    if (!list.contains(ref.cell)) list.add(ref.cell);
  }
  if (byModule.isEmpty) {
    return const ShowSourceCellsResult(ShowSourceCellsOutcome.nothingMaps);
  }

  HierarchyNode? scope;
  final current = tree.selected;
  if (current != null && byModule.containsKey(current.moduleName)) {
    scope = current;
  } else {
    for (final node in hierarchyPreOrder(model)) {
      if (byModule.containsKey(node.moduleName)) {
        scope = node;
        break;
      }
    }
  }
  if (scope == null) {
    return const ShowSourceCellsResult(ShowSourceCellsOutcome.nothingMaps);
  }

  final shown = byModule[scope.moduleName]!;
  var elsewhere = 0;
  for (final entry in byModule.entries) {
    if (entry.key != scope.moduleName) elsewhere += entry.value.length;
  }
  final elements = <SelectedElement>{
    for (final cell in shown) SelectedElement.cell(cellId: cell),
  };
  final selection = Selection(elements: elements, primary: elements.first);

  if (current != scope) {
    tab.read(hierarchyTreeProvider.notifier).selectScope(scope);
    tab.read(scopeFlashProvider.notifier).flash(scope.path);
  }
  final notifier = tab.read(selectedElementProvider.notifier);
  if (fromPeer) {
    notifier.replaceFromPeer(selection);
  } else {
    notifier.replace(selection);
  }
  return ShowSourceCellsResult(
    ShowSourceCellsOutcome.shown,
    selection: selection,
    scope: scope,
    elsewhere: elsewhere,
  );
}
