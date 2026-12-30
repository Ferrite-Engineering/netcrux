// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_material/crux_material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/hierarchy/providers/scope_flash_notifier.dart';
import 'package:netcrux/features/hierarchy/widgets/hierarchy_leaf_row.dart';
import 'package:netcrux/features/hierarchy/widgets/hierarchy_tree_row.dart';
import 'package:netcrux/features/project/providers/liberty_cell_providers.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/viewer/providers/reveal_request_notifier.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/hierarchy/hierarchy_walk.dart';
import 'package:netcrux/services/notes/review_note_threads.dart';
import 'package:netcrux/services/session/annotation_store_provider.dart';

/// Left-pane hierarchy tree browser.
///
/// Renders the elaborated [NetlistModel] as an indented expand/collapse
/// tree rooted at the top module. Filtering is a case-insensitive
/// substring match against either the instance name *or* the module
/// name of each scope, and against the name or type of each primitive
/// cell; matching cells are listed under their scope, a page at a time.
/// A parent is rendered when any descendant matches so the user can
/// still see where the hit lives.
///
/// Interactions: click-to-select, expand/collapse via chevron, inline
/// filter field; a cell row selects the cell and reveals it on the
/// canvas.
class HierarchyTreePanel extends ConsumerStatefulWidget {
  /// Creates a hierarchy tree panel.
  const HierarchyTreePanel({super.key});

  @override
  ConsumerState<HierarchyTreePanel> createState() => _HierarchyTreePanelState();
}

class _HierarchyTreePanelState extends ConsumerState<HierarchyTreePanel> {
  late final TextEditingController _filterController;

  // How many matching cells each scope lists, keyed by scope path, for the
  // filter in [_cellLimitsFilter]. A new filter starts every scope over at
  // one page.
  final Map<String, int> _cellLimits = <String, int>{};
  String _cellLimitsFilter = '';

  int _cellLimitFor(HierarchyNode scope) =>
      _cellLimits[scope.path.join('/')] ?? kHierarchyCellPageSize;

  void _showMoreCells(HierarchyNode scope) {
    setState(() {
      final key = scope.path.join('/');
      _cellLimits[key] = _cellLimitFor(scope) + kHierarchyCellPageSize;
    });
  }

  @override
  void initState() {
    super.initState();
    _filterController = TextEditingController(
      text: ref.read(hierarchyTreeProvider).filterText,
    );
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10N.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(hierarchyTreeProvider);
    if (state.filterText != _cellLimitsFilter) {
      _cellLimitsFilter = state.filterText;
      _cellLimits.clear();
    }

    // Sync the controller back to the notifier state when something
    // else (CLI launch, test override) loaded a different filter.
    if (_filterController.text != state.filterText) {
      _filterController.value = TextEditingValue(
        text: state.filterText,
        selection: TextSelection.collapsed(offset: state.filterText.length),
      );
    }

    return Material(
      color: theme.colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _HierarchyFilterField(controller: _filterController),
          const Divider(height: 1),
          Expanded(
            child: _HierarchyTreeBody(
              state: state,
              l10n: l10n,
              cellLimitFor: _cellLimitFor,
              onShowMoreCells: _showMoreCells,
            ),
          ),
        ],
      ),
    );
  }
}

class _HierarchyFilterField extends ConsumerWidget {
  const _HierarchyFilterField({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = L10N.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      // Its own semantics container: otherwise the field becomes the node
      // that also carries the dock's region label and header text, so it is
      // announced as "Browser dock Hierarchy Filter scopes…", and the dock's
      // Hide Panel button and every tree row are read as its children.
      child: Semantics(
        container: true,
        child: TextField(
          controller: controller,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.filter_alt_outlined, size: 18),
            hintText: l10n.hierarchyFilterHint,
            border: const OutlineInputBorder(),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: l10n.hierarchyClearFilterTooltip,
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () {
                      controller.clear();
                      ref
                          .read(hierarchyTreeProvider.notifier)
                          .setFilterText('');
                    },
                  ),
          ),
          onChanged: (value) =>
              ref.read(hierarchyTreeProvider.notifier).setFilterText(value),
        ),
      ),
    );
  }
}

class _HierarchyTreeBody extends ConsumerWidget {
  const _HierarchyTreeBody({
    required this.state,
    required this.l10n,
    required this.cellLimitFor,
    required this.onShowMoreCells,
  });

  final HierarchyTreeState state;
  final L10N l10n;
  final int Function(HierarchyNode scope) cellLimitFor;
  final void Function(HierarchyNode scope) onShowMoreCells;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = state.model;
    final root = state.root;
    if (model == null) {
      // Distinguish "no design loaded" (truly empty tab) from
      // "elaboration failed" (project pointed at sources but yosys
      // missing, file not found, parse error, …). Without this branch
      // the user sees the "Open a design" placeholder even after
      // selecting a project whose elaboration just threw.
      final loadedAsync = ref.watch(loadedNetlistProvider);
      if (loadedAsync.hasError) {
        final error = loadedAsync.error;
        final message = error is LoadedNetlistException
            ? error.message
            : '$error';
        // The pipeline's own messages already start with "Elaboration
        // failed"; prefixing them again read "Elaboration failed:
        // Elaboration failed ...".
        return _EmptyMessage(
          text: message.startsWith('Elaboration failed')
              ? message
              : l10n.hierarchyEmptyElaborationFailed(message),
          isError: true,
        );
      }
      return _EmptyMessage(text: l10n.hierarchyEmptyNoDesign);
    }
    if (root == null) {
      return _EmptyMessage(text: l10n.hierarchyEmptyNoTop);
    }
    final rows = buildHierarchyEntries(
      model: model,
      state: state,
      cellLimitFor: cellLimitFor,
    );
    if (rows.isEmpty) {
      // The model has a root, but the filter wiped everything out.
      return _EmptyMessage(text: l10n.hierarchyFilterNoMatches);
    }
    return _HierarchyTreeList(
      rows: rows,
      state: state,
      onShowMoreCells: onShowMoreCells,
    );
  }
}

/// The tree rows as one keyboard stop.
///
/// Tab reaches the tree once, on the row holding the stop: the selected
/// scope when the selection changed since the tree last had focus,
/// otherwise the row focused last. Inside it:
///
/// | Key          | Effect                                                   |
/// |--------------|----------------------------------------------------------|
/// | Up / Down    | Previous / next visible row                              |
/// | Home / End   | First / last row                                         |
/// | Right        | Expand; on an expanded row, move to its first child      |
/// | Left         | Collapse; on a collapsed or leaf row, move to its parent |
/// | Enter, Space | Select the scope, or show the cell (handled by the row) |
///
/// While the filter is active, the cells that match it are leaf rows under
/// their scope. Choosing one selects it and reveals it on the canvas, the
/// same as choosing a Search result.
///
/// Focus moves between real per-row focus nodes (roving focus), so a screen
/// reader announces each row as it arrives. A row that has not been built
/// yet is scrolled into view first and focused once it is laid out.
class _HierarchyTreeList extends ConsumerStatefulWidget {
  const _HierarchyTreeList({
    required this.rows,
    required this.state,
    required this.onShowMoreCells,
  });

  final List<HierarchyListEntry> rows;
  final HierarchyTreeState state;
  final void Function(HierarchyNode scope) onShowMoreCells;

  @override
  ConsumerState<_HierarchyTreeList> createState() => _HierarchyTreeListState();
}

class _HierarchyTreeListState extends ConsumerState<_HierarchyTreeList> {
  final ScrollController _scroll = ScrollController();
  final Map<String, FocusNode> _nodes = <String, FocusNode>{};
  String? _stopKey;
  String? _lastSelectedKey;
  bool _pruneScheduled = false;

  static String _keyOf(HierarchyListEntry row) => row.key;

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _nodeFor(String key) =>
      _nodes[key] ??= FocusNode(debugLabel: 'Hierarchy row $key');

  bool get _treeHasFocus => _nodes.values.any((node) => node.hasFocus);

  /// Keeps the Tab stop on a row that exists, following the selection when
  /// it changes while the tree is not being walked.
  void _settleStop(List<String> keys) {
    final selected = widget.state.selected;
    final selectedKey = selected?.path.join('/');
    if (selectedKey != _lastSelectedKey) {
      _lastSelectedKey = selectedKey;
      if (!_treeHasFocus && keys.contains(selectedKey)) _stopKey = selectedKey;
    }
    final stop = _stopKey;
    if (stop != null && keys.contains(stop)) return;
    // The stop's row went away (a collapse, a filter): the nearest ancestor
    // still showing takes it, else the first row. A cell row's ancestor is
    // its scope, the part of its key before the NUL separator.
    var candidate = stop;
    final cellSeparator = candidate?.indexOf('\u0000') ?? -1;
    if (candidate != null && cellSeparator != -1) {
      candidate = candidate.substring(0, cellSeparator);
      if (keys.contains(candidate)) {
        _stopKey = candidate;
        return;
      }
    }
    while (candidate != null && candidate.isNotEmpty) {
      final cut = candidate.lastIndexOf('/');
      candidate = cut == -1 ? '' : candidate.substring(0, cut);
      if (keys.contains(candidate)) {
        _stopKey = candidate;
        return;
      }
    }
    _stopKey = keys.contains(selectedKey) ? selectedKey : keys.first;
  }

  /// Disposes the focus nodes of rows that are no longer in the tree, after
  /// the frame that removed them has unmounted their widgets.
  void _schedulePrune(List<String> keys) {
    if (_pruneScheduled) return;
    _pruneScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pruneScheduled = false;
      if (!mounted) return;
      final live = widget.rows.map(_keyOf).toSet();
      final stale = _nodes.keys.where((key) => !live.contains(key)).toList();
      for (final key in stale) {
        _nodes.remove(key)?.dispose();
      }
    });
  }

  void _onRowFocused(String key) {
    // Deferred: this runs from a focus-node listener, and the rebuild it
    // triggers changes other rows' focus-node properties.
    scheduleMicrotask(() {
      if (!mounted || _stopKey == key) return;
      setState(() => _stopKey = key);
    });
  }

  void _focusRow(int index) {
    final rows = widget.rows;
    if (index < 0 || index >= rows.length) return;
    final key = _keyOf(rows[index]);
    if (_stopKey != key) setState(() => _stopKey = key);
    _scrollIntoView(index);
    final node = _nodes[key];
    if (node != null && node.context != null) {
      node.requestFocus();
      return;
    }
    // Not built yet: it is after the scroll above lays it out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nodes[key]?.requestFocus();
    });
  }

  void _scrollIntoView(int index) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final top = index * HierarchyTreeRow.rowHeight;
    final bottom = top + HierarchyTreeRow.rowHeight;
    double? target;
    if (top < position.pixels) {
      target = top;
    } else if (bottom > position.pixels + position.viewportDimension) {
      target = bottom - position.viewportDimension;
    }
    if (target == null) return;
    _scroll.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  /// The row focus callback for the row keyed [key]: arriving on a row
  /// moves the Tab stop to it.
  ValueChanged<bool> _focusHandlerFor(String key) => (focused) {
    if (focused) _onRowFocused(key);
  };

  /// Selects the cell of [entry] and reveals it on the canvas: its scope
  /// becomes the shown scope, the trace overlay clears, and the canvas
  /// centres on the cell once that scope is laid out. The same steps as
  /// choosing a cell in Search.
  void _revealCell(HierarchyCellEntry entry) {
    ref
      ..read(hierarchyTreeProvider.notifier).selectScope(entry.scope)
      ..read(traceOverlayProvider.notifier).clear()
      ..read(
        selectedElementProvider.notifier,
      ).select(SelectedElement.cell(cellId: entry.cellName))
      ..read(revealRequestProvider.notifier).request(entry.cellName);
  }

  /// Whether the row at [index] is showing its children.
  bool _showsChildren(int index) {
    final rows = widget.rows;
    return index + 1 < rows.length && rows[index + 1].depth > rows[index].depth;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final rows = widget.rows;
    final current = rows.indexWhere(
      (row) => _nodes[_keyOf(row)]?.hasPrimaryFocus ?? false,
    );
    if (current == -1) return KeyEventResult.ignored;
    final row = rows[current];
    final scopeRow = row is HierarchyVisibleRow ? row : null;
    final notifier = ref.read(hierarchyTreeProvider.notifier);
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _focusRow(current + 1);
      case LogicalKeyboardKey.arrowUp:
        _focusRow(current - 1);
      case LogicalKeyboardKey.home:
        _focusRow(0);
      case LogicalKeyboardKey.end:
        _focusRow(rows.length - 1);
      case LogicalKeyboardKey.arrowRight:
        if (scopeRow == null) return KeyEventResult.handled;
        if (_showsChildren(current)) {
          _focusRow(current + 1);
        } else if (scopeRow.hasChildren) {
          notifier.expandScope(scopeRow.node);
        }
      case LogicalKeyboardKey.arrowLeft:
        if (scopeRow != null &&
            scopeRow.hasChildren &&
            _showsChildren(current) &&
            !scopeRow.node.isRoot) {
          notifier.collapseScope(scopeRow.node);
        } else {
          final parent = rows.lastIndexWhere(
            (candidate) => candidate.depth == row.depth - 1,
            current,
          );
          if (parent != -1) _focusRow(parent);
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final rows = widget.rows;
    final keys = rows.map(_keyOf).toList();
    _settleStop(keys);
    _schedulePrune(keys);
    // The pending scope-flash request (an inbound scope cross-probe cue). Only
    // the row whose node path matches receives the flash token, so exactly one
    // row pulses.
    final flash = ref.watch(scopeFlashProvider);
    final selectedElement = ref.watch(selectedElementProvider).primary;
    final notifier = ref.read(hierarchyTreeProvider.notifier);
    final l10n = L10N.of(context);
    // Each scope's cell area from the cell libraries, summed per module the
    // first time a row of it is built and kept for the design.
    final areas = ref.watch(moduleAreaRollupProvider);
    // Open review threads per module (netcrux#112): a note is on an element
    // of a module, so every instance of that module shows the count.
    final openNotes = openReviewNotesByModule(
      ref.watch(annotationSnapshotProvider).annotations,
    );
    String? areaLabelOf(HierarchyVisibleRow row) {
      final area = areas?.areaOf(row.moduleName);
      if (area == null || !area.isKnown) return null;
      return area.partial
          ? l10n.hierarchyAreaPartialLabel(area.area)
          : l10n.hierarchyAreaLabel(area.area);
    }

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          controller: _scroll,
          itemExtent: HierarchyTreeRow.rowHeight,
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final entry = rows[index];
            final key = keys[index];
            final onFocusChange = _focusHandlerFor(key);
            switch (entry) {
              case HierarchyCellEntry():
                return HierarchyLeafRow(
                  key: ValueKey<String>(key),
                  depth: entry.depth,
                  icon: Icons.memory_outlined,
                  label: entry.cellName,
                  detail: entry.cellType,
                  elideLabelStart: true,
                  tooltip: entry.cellName,
                  semanticLabel: l10n.hierarchyCellRowSemantics(
                    entry.cellName,
                    entry.cellType,
                  ),
                  isSelected:
                      state.isSelected(entry.scope) &&
                      selectedElement ==
                          SelectedElement.cell(cellId: entry.cellName),
                  focusNode: _nodeFor(key),
                  isTabStop: key == _stopKey,
                  onFocusChange: onFocusChange,
                  onActivate: () => _revealCell(entry),
                );
              case HierarchyMoreCellsEntry():
                final label = l10n.hierarchyShowMoreCells(entry.hiddenCount);
                return HierarchyLeafRow(
                  key: ValueKey<String>(key),
                  depth: entry.depth,
                  icon: Icons.more_horiz,
                  label: label,
                  semanticLabel: label,
                  focusNode: _nodeFor(key),
                  isTabStop: key == _stopKey,
                  onFocusChange: onFocusChange,
                  onActivate: () => widget.onShowMoreCells(entry.scope),
                );
              case HierarchyVisibleRow():
                break;
            }
            final row = entry;
            final flashSignal = (flash != null && key == flash.pathKey)
                ? flash.nonce
                : null;
            return HierarchyTreeRow(
              key: ValueKey<String>(key),
              node: row.node,
              depth: row.depth,
              isExpanded: _showsChildren(index),
              isSelected: state.isSelected(row.node),
              hasChildren: row.hasChildren,
              cellCount: row.cellCount,
              areaLabel: areaLabelOf(row),
              openNotes: openNotes[row.moduleName] ?? 0,
              instanceName: row.instanceName,
              moduleName: row.moduleName,
              flashSignal: flashSignal,
              focusNode: _nodeFor(key),
              isTabStop: key == _stopKey,
              onFocusChange: onFocusChange,
              onTap: () => notifier.selectScope(row.node),
              onToggleExpand: row.hasChildren
                  ? () => notifier.toggleScope(row.node)
                  : null,
            );
          },
        ),
      ),
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  const _EmptyMessage({required this.text, this.isError = false});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isError
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (isError)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Icon(
                  Icons.error_outline,
                  color: color,
                ),
              ),
            SelectableText(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// How many matching cells the filtered tree lists under one scope before it
/// offers a "show more" row, and how many each activation of that row adds.
/// A post-synthesis scope can hold tens of thousands of cells; a filter as
/// loose as one letter must not build a row for each of them.
const int kHierarchyCellPageSize = 100;

/// One row of the hierarchy tree: a scope ([HierarchyVisibleRow]), or, while
/// the filter is active, a matching cell listed under its scope
/// ([HierarchyCellEntry]) and the row that lists more of them
/// ([HierarchyMoreCellsEntry]).
sealed class HierarchyListEntry {
  const HierarchyListEntry();

  /// Indent depth: 0 = root, 1 = first level, …
  int get depth;

  /// Identity of the row across rebuilds — its focus node and Tab stop are
  /// keyed by it. A scope's key is its path joined with `/`; a cell row's
  /// key extends its scope's key past a NUL separator, which no instance
  /// name contains.
  String get key;
}

/// Flattened row produced by [buildVisibleRows] for one visible scope.
class HierarchyVisibleRow extends HierarchyListEntry {
  /// Creates a visible row.
  const HierarchyVisibleRow({
    required this.node,
    required this.depth,
    required this.instanceName,
    required this.moduleName,
    required this.hasChildren,
    required this.cellCount,
  });

  /// The [HierarchyNode] this row represents.
  final HierarchyNode node;

  @override
  final int depth;

  @override
  String get key => node.path.join('/');

  /// Display label for this row (instance name or top-module name).
  final String instanceName;

  /// Module name behind this instance — shown in parentheses to the
  /// right of [instanceName].
  final String moduleName;

  /// True when the row has at least one user-defined-module child
  /// that the expand chevron can descend into.
  final bool hasChildren;

  /// Total cell count inside this scope (primitives + child instances).
  final int cellCount;
}

/// A cell that matches the filter, listed as a leaf under [scope].
///
/// Only primitive cells are listed this way. An instance of a user module is
/// a scope, so it already has a scope row, and choosing that row pushes into
/// it as before.
class HierarchyCellEntry extends HierarchyListEntry {
  /// Creates a cell row.
  const HierarchyCellEntry({
    required this.scope,
    required this.cellName,
    required this.cellType,
    required this.depth,
  });

  /// The scope the cell lives in.
  final HierarchyNode scope;

  /// The cell's instance name, which is also its schematic cell id.
  final String cellName;

  /// The cell's type (a primitive or cell-library name such as `SB_LUT4`).
  final String cellType;

  @override
  final int depth;

  @override
  String get key => '${scope.path.join('/')}\u0000$cellName';
}

/// The last row under [scope] when more cells match than are listed.
class HierarchyMoreCellsEntry extends HierarchyListEntry {
  /// Creates a "show more" row.
  const HierarchyMoreCellsEntry({
    required this.scope,
    required this.hiddenCount,
    required this.depth,
  });

  /// The scope whose cell list this row extends.
  final HierarchyNode scope;

  /// How many matching cells are not listed yet.
  final int hiddenCount;

  @override
  final int depth;

  @override
  String get key => '${scope.path.join('/')}\u0000\u0000more';
}

/// The scope rows of the tree; the same walk as [buildHierarchyEntries]
/// without the cell rows.
///
/// Exposed at the top level so it's directly unit-testable without
/// pumping widgets.
List<HierarchyVisibleRow> buildVisibleRows({
  required NetlistModel model,
  required HierarchyTreeState state,
}) => buildHierarchyEntries(
  model: model,
  state: state,
).whereType<HierarchyVisibleRow>().toList();

/// Walks the [HierarchyNode] tree starting at [HierarchyTreeState.root]
/// and produces the flattened list of rows the [ListView.builder]
/// should paint. Applies expansion + filter rules:
///
///   - A scope is included when it is the root, when the user has
///     expanded its parent (so the row is structurally visible), AND
///     when its label matches the filter — or when any descendant
///     matches, so the user sees the path that leads to the hit.
///   - The filter is a case-insensitive substring against the instance
///     name or the module name of a scope, and against the name or the
///     type of a primitive cell.
///   - While the filter is active, the primitive cells of each scope that
///     match it follow the scope's row as leaf rows, at most
///     [cellLimitFor] of them (default [kHierarchyCellPageSize]), then one
///     [HierarchyMoreCellsEntry] when more match. A scope whose cells
///     match is kept even when its own name does not.
///   - With an empty filter, only the expand/collapse state matters and no
///     cell rows are produced.
List<HierarchyListEntry> buildHierarchyEntries({
  required NetlistModel model,
  required HierarchyTreeState state,
  int Function(HierarchyNode scope)? cellLimitFor,
}) {
  final root = state.root;
  if (root == null) return const <HierarchyListEntry>[];
  final filter = state.filterText.toLowerCase();
  final rows = <HierarchyListEntry>[];

  bool nameMatches(HierarchyNode node) {
    if (filter.isEmpty) return true;
    final instanceName = node.displayName.toLowerCase();
    final moduleName = node.moduleName.toLowerCase();
    return instanceName.contains(filter) || moduleName.contains(filter);
  }

  bool matches(HierarchyNode node) =>
      nameMatches(node) ||
      _matchingCells(node, model, filter, stopAfterFirst: true).isNotEmpty;

  // Both walks keep an explicit stack and never enter a recursive
  // instantiation (HierarchyWalkFrame.isRecursive) or a scope past the
  // depth bound: a module that instantiates itself, filtered for a name it
  // does not contain, used to recurse until the stack overflowed. A
  // recursive instance is still listed — it is a real instance — but as a
  // leaf, since everything inside it is already inside the ancestor of the
  // same module.
  final keep = filter.isEmpty
      ? null
      : _scopesWithMatchAtOrBelow(root, model, matches);

  final path = HierarchyWalkPath();
  final stack = <HierarchyWalkFrame>[HierarchyWalkFrame.root(root)];
  var scopes = 0;
  while (stack.isNotEmpty && scopes < maxHierarchyWalkScopes) {
    final frame = stack.removeLast();
    path.enter(frame);
    final node = frame.node;
    if (keep != null && keep[node] != true) continue;
    final children = frame.canDescend
        ? node.childInstanceNames(model)
        : const <String>[];
    final module = node.resolve(model);
    final cellCount = module?.cells.length ?? 0;
    scopes++;
    rows.add(
      HierarchyVisibleRow(
        node: node,
        depth: frame.depth,
        instanceName: node.displayName,
        moduleName: node.moduleName,
        hasChildren: children.isNotEmpty,
        cellCount: cellCount,
      ),
    );
    if (filter.isNotEmpty) {
      final cells = _matchingCells(node, model, filter);
      final limit = cellLimitFor?.call(node) ?? kHierarchyCellPageSize;
      final shown = cells.length < limit ? cells.length : limit;
      for (var i = 0; i < shown; i++) {
        final (name, type) = cells[i];
        rows.add(
          HierarchyCellEntry(
            scope: node,
            cellName: name,
            cellType: type,
            depth: frame.depth + 1,
          ),
        );
      }
      if (cells.length > shown) {
        rows.add(
          HierarchyMoreCellsEntry(
            scope: node,
            hiddenCount: cells.length - shown,
            depth: frame.depth + 1,
          ),
        );
      }
    }
    // Expand children when the user has expanded this node OR when
    // the filter is active (so all hits are visible at once).
    final descend = state.isExpanded(node) || filter.isNotEmpty;
    if (!descend) continue;
    // Last-first, so the first child is the next row.
    for (var i = children.length - 1; i >= 0; i--) {
      final child = node.child(model, children[i]);
      if (child == null) continue;
      stack.add(path.childFrame(child));
    }
  }
  return rows;
}

/// The primitive cells of [node] whose name or type contains [filter]
/// (already lower-cased), as `(name, type)` in the module's cell order.
/// Instances of user modules are skipped: they are scopes, not leaves.
List<(String, String)> _matchingCells(
  HierarchyNode node,
  NetlistModel model,
  String filter, {
  bool stopAfterFirst = false,
}) {
  if (filter.isEmpty) return const <(String, String)>[];
  final module = node.resolve(model);
  if (module == null) return const <(String, String)>[];
  final result = <(String, String)>[];
  for (final entry in module.cells.entries) {
    final type = entry.value.type;
    final definition = model.modules[type];
    if (definition != null && !definition.isBlackBox) continue;
    if (!entry.key.toLowerCase().contains(filter) &&
        !type.toLowerCase().contains(filter)) {
      continue;
    }
    result.add((entry.key, type));
    if (stopAfterFirst) break;
  }
  return result;
}

/// Every scope under [root] mapped to whether it, or anything below it,
/// satisfies [matches] — what the filter needs to keep the path to a hit
/// visible. One post-order pass, so each scope is examined once, and at
/// most [maxHierarchyWalkScopes] scopes are entered; a scope past either
/// bound is judged by its own name alone.
Map<HierarchyNode, bool> _scopesWithMatchAtOrBelow(
  HierarchyNode root,
  NetlistModel model,
  bool Function(HierarchyNode node) matches,
) {
  final result = <HierarchyNode, bool>{};
  final path = HierarchyWalkPath();
  final stack = <({HierarchyWalkFrame frame, List<HierarchyNode>? children})>[
    (frame: HierarchyWalkFrame.root(root), children: null),
  ];
  var entered = 0;
  while (stack.isNotEmpty) {
    final top = stack.removeLast();
    final frame = top.frame;
    final node = frame.node;
    final children = top.children;
    if (children == null) {
      // First visit, in pre-order: queue the children, then come back to
      // this scope once they have all been judged.
      path.enter(frame);
      final expand = frame.canDescend && entered++ < maxHierarchyWalkScopes;
      final kids = <HierarchyNode>[
        if (expand)
          for (final name in node.childInstanceNames(model))
            ?node.child(model, name),
      ];
      stack.add((frame: frame, children: kids));
      for (final child in kids) {
        stack.add((frame: path.childFrame(child), children: null));
      }
      continue;
    }
    result[node] =
        matches(node) || children.any((child) => result[child] ?? false);
  }
  return result;
}
