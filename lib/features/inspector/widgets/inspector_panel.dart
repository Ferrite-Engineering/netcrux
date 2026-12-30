// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_dock/crux_dock.dart';
import 'package:crux_liberty/crux_liberty.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/core/providers/pro_overlay_installed_provider.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/inspector/providers/inspector_providers.dart';
import 'package:netcrux/features/inspector/providers/received_timing_path_provider.dart';
import 'package:netcrux/features/inspector/services/parameter_value_text.dart';
import 'package:netcrux/features/inspector/services/pin_tie_text.dart';
import 'package:netcrux/features/inspector/widgets/annotation_inspector_section.dart';
import 'package:netcrux/features/inspector/widgets/overlay_inspector_section.dart';
import 'package:netcrux/features/inspector/widgets/timing_path_inspector_section.dart';
import 'package:netcrux/features/overlay/providers/net_overlay_providers.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/liberty_cell_providers.dart';
import 'package:netcrux/features/viewer/providers/schematic_canvas_key_provider.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/services/go_to_source_in_editor.dart';
import 'package:netcrux/features/workspace/services/pro_action_gate.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/custom_cell_symbols/custom_cell_symbol_openers.dart';
import 'package:netcrux/services/host_bridge/editor_host_providers.dart';
import 'package:netcrux/services/liberty/liberty_cell_index.dart';
import 'package:netcrux/services/liberty/module_area_rollup.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/source_pane/source_pane_openers.dart';
import 'package:netcrux/services/yosys/rohd_netlist_extensions.dart';
import 'package:netcrux/shared/widgets/netcrux_feature_tier_badge.dart';
import 'package:path/path.dart' as p;

/// The right dock's Inspector: the properties of the schematic's primary
/// selection, on the shared [CruxInspector].
///
/// - cell: instance, type, kind, parameters and the port-binding table, each
///   pin with what it is tied to;
/// - port: direction, width and what it is tied to; boundary port: direction
///   and width;
/// - wire: net, driver and every sink (built lazily: the clock net of a
///   flattened SoC selects the whole design);
/// - then the Pro overlay's sections ([proInspectorSectionsProvider]), and
///   the element's annotations, editable in place.
///
/// Mounted inside the tab's provider scope, so it reads and writes that
/// tab's selection, annotations and drafts. The schematic's *Properties*
/// entry, `View > Properties` and its shortcut open it with focus
/// ([inspectorControllerProvider]); Escape returns focus to the canvas, and
/// a second Escape there clears the selection. Double-click on a cell is not
/// an opener: it pushes into the cell's module.
class InspectorPanel extends ConsumerWidget {
  /// Creates an inspector panel.
  const InspectorPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = L10N.of(context);
    final primary = ref.watch(selectedElementProvider).primary;
    final tree = ref.watch(hierarchyTreeProvider);
    final laidOut =
        ref.watch(currentLaidOutGraphProvider).value ?? LaidOutGraph.empty;
    final model = tree.model;
    final module = (model == null) ? null : tree.selected?.resolve(model);
    final schematic = laidOut.graph;
    final liberty =
        ref.watch(libertyCellSymbolsProvider).value ?? LibertyCellSymbols.none;
    final libraries =
        ref.watch(libertyCellIndexProvider).value ?? LibertyCellIndex.empty;
    final areas = ref.watch(moduleAreaRollupProvider);
    // A cell the schematic hides (a memory-init cell, or one wired only to
    // constants) is still in the netlist, and search still selects it: the
    // Inspector describes it from the model.
    final cells = <String, SchematicCell?>{};
    SchematicCell? cellNamed(String cellId) => cells.putIfAbsent(
      cellId,
      () =>
          schematic.cells.where((c) => c.id == cellId).firstOrNull ??
          (model == null || module == null
              ? null
              : SchematicGraphBuilder(
                  liberty: liberty,
                ).cellOf(model, module, cellId)),
    );
    // The library record of a selected cell, when a cell library defines
    // its type and no module of the design does.
    LibertyCellRecord? recordOf(String cellId) {
      if (model == null) return null;
      final type = module?.cells[cellId]?.type ?? cellNamed(cellId)?.type;
      return type == null ? null : libraries.forCellType(model, type);
    }

    // The summed area of a selected instance of a module of the design.
    ModuleArea? moduleAreaOf(String cellId) {
      final type = module?.cells[cellId]?.type;
      final child = type == null ? null : model?.modules[type];
      if (child == null || child.isBlackBox) return null;
      final area = areas?.areaOf(type!);
      return area != null && area.isKnown ? area : null;
    }

    final overlayInstalled = ref.watch(proOverlayInstalledProvider);
    final editorHosted = ref.watch(isEditorHostedProvider);
    final pro = ref.watch(proInspectorSectionsProvider);
    final overlayMarks = ref.watch(netOverlayScopeMarksProvider);

    bool resolves(SelectedElement element) => switch (element) {
      SelectedElementNone() => false,
      SelectedElementCell(:final cellId) =>
        module?.cells[cellId] != null ||
            schematic.cells.any((c) => c.id == cellId),
      SelectedElementPort(:final cellId) =>
        module?.cells[cellId] != null ||
            schematic.cells.any((c) => c.id == cellId),
      SelectedElementBoundaryPort() => true,
      SelectedElementWire(:final edgeId) => schematic.edges.any(
        (e) => e.id == edgeId,
      ),
    };

    final timingPath = ref.watch(receivedTimingPathProvider) != null;
    final inspector = CruxInspector<SelectedElement>(
      selection: primary is SelectedElementNone ? null : primary,
      controller: ref.watch(inspectorControllerProvider),
      onEscape: () =>
          focusSchematicCanvas(ref.read(schematicCanvasKeyProvider)),
      emptyMessage: l10n.inspectorEmpty,
      title: (element) => inspectorHeading(l10n, element),
      heldMessage: (element) =>
          l10n.inspectorHeldMessage(inspectorHeading(l10n, element)),
      // "Go to source" is offered here as well as on the schematic context
      // menu: the Inspector is where someone reading an element's details
      // asks where it comes from. It is the Pro RTL source pane's action,
      // so it carries the tier badge and goes through the same gate as the
      // menu entry; the opener falls back to the active selection.
      headerActions: (context, element) => <Widget>[
        // Inside an editor the RTL is in the editor, not in a source pane of
        // NetCrux's own, so the action opens it there and carries no tier.
        // The label is the short one: the dock is narrow, and narrower than
        // the label the button shrinks with it ellipsized (the whole label
        // stays its screen-reader name and its hover text).
        if (editorHosted)
          _goToSourceButton(
            l10n,
            onPressed: () => goToSourceInEditor(context, ref, element),
          )
        else ...<Widget>[
          _goToSourceButton(
            l10n,
            onPressed: () {
              if (!allowProAction(
                context,
                ref,
                NetcruxAction.openSourceForElement,
              )) {
                return;
              }
              ref.read(openSourceForElementOpenerProvider)(context, ref);
            },
          ),
          const SizedBox(width: 4),
          NetCruxFeatureTierBadge(
            requiredTier: NetcruxAction.openSourceForElement.requiredTier,
          ),
        ],
      ],
      sections: <CruxInspectorSectionBuilder<SelectedElement>>[
        (context, element) => switch (element) {
          SelectedElementCell(:final cellId) => _cellSection(
            context,
            ref,
            l10n,
            cellNamed(cellId),
            offerSymbolEditor: !overlayInstalled,
            moduleArea: moduleAreaOf(cellId),
          ),
          SelectedElementPort(:final cellId, :final portName) => _portSection(
            l10n,
            cellNamed(cellId),
            module,
            cellId,
            portName,
          ),
          SelectedElementBoundaryPort(:final portName) => _boundaryPortSection(
            l10n,
            module,
            portName,
          ),
          SelectedElementWire() || SelectedElementNone() => null,
        },
        (context, element) => element is SelectedElementCell
            ? _librarySection(l10n, recordOf(element.cellId))
            : null,
        (context, element) => element is SelectedElementCell
            ? _libraryPinsSection(l10n, recordOf(element.cellId))
            : null,
        (context, element) => element is SelectedElementCell
            ? _supplyPinsSection(l10n, recordOf(element.cellId))
            : null,
        (context, element) => element is SelectedElementCell
            ? _parametersSection(l10n, module, element.cellId)
            : null,
        (context, element) => element is SelectedElementCell
            ? _portsSection(l10n, cellNamed(element.cellId), module)
            : null,
        (context, element) => element is SelectedElementWire
            ? _wireSection(l10n, schematic, module, element)
            : null,
        // What the tab's overlay files say about the element.
        (context, element) =>
            overlayInspectorSection(l10n, overlayLookOf(overlayMarks, element)),
        ...pro,
        (context, element) => resolves(element)
            ? AnnotationInspectorSection(element: element)
            : null,
      ],
    );
    return Material(
      color: theme.colorScheme.surface,
      // A timing path a peer sent sits above the selection's sections, so
      // it reads the same whatever is selected; bounded, so a long path
      // never pushes the selection's details off the panel.
      child: timingPath
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: const SingleChildScrollView(
                    child: TimingPathInspectorSection(),
                  ),
                ),
                const Divider(height: 1),
                Expanded(child: inspector),
              ],
            )
          : inspector,
    );
  }
}

/// The header's Go to source button. Flexible, its label on one ellipsized
/// line, so a narrow Inspector shrinks it instead of overflowing the header;
/// the hover text gives the whole label back to the pointer, and the Text
/// keeps it whole for a screen reader (so the tooltip stays out of the
/// semantics tree, or the name would be read twice).
Widget _goToSourceButton(L10N l10n, {required VoidCallback onPressed}) =>
    Flexible(
      child: Tooltip(
        message: l10n.inspectorGoToSource,
        excludeFromSemantics: true,
        child: TextButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.code, size: 14),
          label: Text(
            l10n.inspectorGoToSource,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          style: TextButton.styleFrom(
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          ),
        ),
      ),
    );

/// The Inspector's heading for [element]: its kind and canvas id.
String inspectorHeading(L10N l10n, SelectedElement element) =>
    switch (element) {
      SelectedElementNone() => l10n.inspectorEmpty,
      SelectedElementCell(:final cellId) => l10n.inspectorHeading(
        l10n.inspectorCellHeader,
        cellId,
      ),
      SelectedElementPort(:final portId) => l10n.inspectorHeading(
        l10n.inspectorPortHeader,
        portId,
      ),
      SelectedElementBoundaryPort(:final portName) => l10n.inspectorHeading(
        l10n.inspectorPortHeader,
        portName,
      ),
      SelectedElementWire(:final edgeId) => l10n.inspectorHeading(
        l10n.inspectorWireHeader,
        edgeId,
      ),
    };

Widget? _cellSection(
  BuildContext context,
  WidgetRef ref,
  L10N l10n,
  SchematicCell? cell, {
  required bool offerSymbolEditor,
  ModuleArea? moduleArea,
}) {
  if (cell == null) return null;
  return CruxInspectorSection(
    title: l10n.inspectorCellHeader,
    children: <Widget>[
      CruxInspectorValueRow(label: l10n.inspectorFieldInstance, value: cell.id),
      CruxInspectorValueRow(label: l10n.inspectorFieldType, value: cell.type),
      CruxInspectorValueRow(
        label: l10n.inspectorFieldKind,
        value: cell.kind.name,
      ),
      // An instance of a module of the design: the area of the library
      // cells inside it, summed down its hierarchy.
      if (moduleArea != null)
        CruxInspectorValueRow(
          label: l10n.inspectorFieldArea,
          value: _areaText(l10n, moduleArea),
        ),
      // The module type's custom symbol is a Pro capability. A build with the
      // overlay shows its own "Custom symbol" section; without it the entry
      // stays here, badged, and its gate says what unlocks it.
      if (offerSymbolEditor)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Flexible(
                child: TextButton(
                  key: const ValueKey<String>('inspectorEditSymbol'),
                  onPressed: () {
                    if (!allowProAction(
                      context,
                      ref,
                      NetcruxAction.editSymbolForCurrentInstance,
                    )) {
                      return;
                    }
                    ref.read(editSymbolForCurrentInstanceOpenerProvider)(
                      context,
                      ref,
                      moduleType: cell.type,
                    );
                  },
                  child: Text(
                    NetcruxAction.editSymbolForCurrentInstance.label(l10n),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              NetCruxFeatureTierBadge(
                requiredTier:
                    NetcruxAction.editSymbolForCurrentInstance.requiredTier,
              ),
            ],
          ),
        ),
    ],
  );
}

String _areaText(L10N l10n, ModuleArea area) => area.partial
    ? l10n.inspectorAreaPartialValue(area.area)
    : l10n.inspectorAreaValue(area.area);

/// The cell's data from its Liberty library: the function of each output,
/// its storage group, its area, the library file the design uses, and every
/// library (one per corner, typically) that defines a cell of that name.
/// Expressions and names are shown as the library writes them.
Widget? _librarySection(L10N l10n, LibertyCellRecord? record) {
  if (record == null) return null;
  final cell = record.cell;
  final storage = cell.storage;
  final functions = cell.functions.entries.toList(growable: false);
  return CruxInspectorSection(
    title: l10n.inspectorLibraryHeader,
    children: <Widget>[
      for (var i = 0; i < functions.length; i++)
        CruxInspectorValueRow(
          // The label names the first row only, so the rows read as a list.
          label: i == 0 ? l10n.inspectorFieldFunction : '',
          value: '${functions[i].key} = ${functions[i].value}',
        ),
      if (storage != null) ...<Widget>[
        CruxInspectorValueRow(
          label: l10n.inspectorFieldStorage,
          value: switch (storage.kind) {
            LibertyStorageKind.flipFlop =>
              storage.nextState != null && storage.clockedOn != null
                  ? l10n.inspectorStorageFlipFlop(
                      storage.nextState!,
                      storage.clockedOn!,
                    )
                  : l10n.inspectorStorageFlipFlopPlain,
            LibertyStorageKind.latch =>
              storage.dataIn != null && storage.enable != null
                  ? l10n.inspectorStorageLatch(
                      storage.dataIn!,
                      storage.enable!,
                    )
                  : l10n.inspectorStorageLatchPlain,
          },
        ),
        if (storage.clear case final clear?)
          CruxInspectorValueRow(label: l10n.inspectorFieldClear, value: clear),
        if (storage.preset case final preset?)
          CruxInspectorValueRow(
            label: l10n.inspectorFieldPreset,
            value: preset,
          ),
      ],
      if (cell.area case final area?)
        CruxInspectorValueRow(
          label: l10n.inspectorFieldArea,
          value: l10n.inspectorAreaValue(area),
        ),
      _libraryFileRow(l10n, record.library.path),
      for (var i = 0; i < record.definedIn.length; i++)
        CruxInspectorValueRow(
          label: i == 0 ? l10n.inspectorFieldDefinedIn : '',
          value: _libraryText(l10n, record.definedIn[i]),
        ),
    ],
  );
}

/// The Library file row: the file's name, with the full [path] as the hover
/// text and as the value a screen reader hears.
///
/// The name may break only after a `.`, `_` or `-` (see [fileNameBreakable]),
/// so a narrow Inspector wraps it between its parts rather than mid-word.
Widget _libraryFileRow(L10N l10n, String path) => Tooltip(
  message: path,
  excludeFromSemantics: true,
  child: MergeSemantics(
    child: Semantics(
      label: l10n.inspectorFieldLibraryFile,
      value: path,
      child: ExcludeSemantics(
        child: CruxInspectorValueRow(
          label: l10n.inspectorFieldLibraryFile,
          value: fileNameBreakable(p.basename(path)),
        ),
      ),
    ),
  ),
);

/// U+200B ZERO WIDTH SPACE: draws nothing, and a line may break after it.
final String kZeroWidthSpace = String.fromCharCode(0x200B);

/// [name] with a [kZeroWidthSpace] after each run of `.`, `_` and `-` that
/// has more of the name after it: the only places a line may break.
///
/// A file name has no spaces, so without these the text wraps at whatever
/// character meets the edge (`sky130_fd_sc_hd__tt_025C_1v80.lib.g` then `z`).
@visibleForTesting
String fileNameBreakable(String name) => name.replaceAllMapped(
  RegExp('[._-]+(?=.)'),
  (m) => '${m[0]}$kZeroWidthSpace',
);

/// One library of the Defined in list: its name, which usually names the
/// corner, and its file.
String _libraryText(L10N l10n, LibertyLibrary library) {
  final file = p.basename(library.path);
  final name = library.name;
  return name == null || name.isEmpty
      ? file
      : l10n.inspectorLibraryCorner(name, file);
}

/// The cell's signal pins as its library declares them, clocks marked.
Widget? _libraryPinsSection(L10N l10n, LibertyCellRecord? record) {
  if (record == null) return null;
  final cell = record.cell;
  final pins = <LibertyPort>[
    for (final port in cell.ports)
      if (!cell.pgPins.containsKey(port.name)) port,
  ];
  if (pins.isEmpty) return null;
  return CruxInspectorSection(
    title: l10n.inspectorLibraryPinsHeader,
    children: <Widget>[
      for (final pin in pins)
        CruxInspectorValueRow(
          label: pin.isVector ? '${pin.name}[${pin.msb}:${pin.lsb}]' : pin.name,
          value: cell.clockPins.contains(pin.name)
              ? l10n.inspectorClockPin(pin.direction.name)
              : pin.direction.name,
        ),
    ],
  );
}

/// The cell's power and ground pins, each with its `pg_type`.
Widget? _supplyPinsSection(L10N l10n, LibertyCellRecord? record) {
  if (record == null || record.cell.pgPins.isEmpty) return null;
  return CruxInspectorSection(
    title: l10n.inspectorSupplyPinsHeader,
    children: <Widget>[
      for (final entry in record.cell.pgPins.entries)
        CruxInspectorValueRow(
          label: entry.key,
          value: entry.value ?? l10n.inspectorSupplyPinNoType,
        ),
    ],
  );
}

Widget? _parametersSection(L10N l10n, Module? module, String cellId) {
  final parameters = module?.cells[cellId]?.parameters;
  if (parameters == null || parameters.isEmpty) return null;
  return CruxInspectorSection(
    title: l10n.inspectorParametersHeader,
    children: <Widget>[
      for (final entry in parameters.entries)
        _parameterRow(entry.key, entry.value),
    ],
  );
}

/// One parameter row. A binary string reads as a number, and the bits Yosys
/// wrote are the row's hover text; the screen reader hears the number alone.
Widget _parameterRow(String name, String value) {
  final text = parameterValueText(value);
  final row = CruxInspectorValueRow(label: name, value: text.display);
  final raw = text.raw;
  if (raw == null) return row;
  return Tooltip(message: raw, excludeFromSemantics: true, child: row);
}

Widget? _portsSection(L10N l10n, SchematicCell? cell, Module? module) {
  if (cell == null) return null;
  final modCell = module?.cells[cell.id];
  return CruxInspectorListSection(
    title: l10n.inspectorPortsHeader,
    itemCount: cell.ports.length,
    itemBuilder: (context, index) {
      final port = cell.ports[index];
      final tie = pinTieText(
        l10n,
        port.tie,
        modCell?.connections[port.name] ?? const <BitRef>[],
        module,
      );
      return CruxInspectorValueRow(
        label: port.name,
        value: l10n.inspectorPortWithTie(port.direction.name, tie),
      );
    },
  );
}

Widget? _portSection(
  L10N l10n,
  SchematicCell? drawnCell,
  Module? module,
  String cellId,
  String portName,
) {
  final cell = module?.cells[cellId];
  final bits = cell?.connections[portName] ?? const <BitRef>[];
  // The drawn pin carries the tie, and the direction of a declared port the
  // netlist left out of `connections`, which the raw cell lacks.
  final drawn = drawnCell?.ports.where((p) => p.name == portName).firstOrNull;
  if (cell == null && drawn == null) return null;
  final direction =
      cell?.portDirections[portName] ?? drawn?.direction ?? PortDirection.input;
  return CruxInspectorSection(
    title: l10n.inspectorPortHeader,
    children: <Widget>[
      CruxInspectorValueRow(label: l10n.inspectorFieldInstance, value: cellId),
      CruxInspectorValueRow(label: 'port', value: portName),
      CruxInspectorValueRow(
        label: l10n.inspectorFieldDirection,
        value: direction.name,
      ),
      CruxInspectorValueRow(
        label: l10n.inspectorFieldWidth,
        value: '${bits.length}',
      ),
      if (drawn != null)
        CruxInspectorValueRow(
          label: l10n.inspectorFieldTiedTo,
          value: pinTieText(l10n, drawn.tie, bits, module),
        ),
    ],
  );
}

Widget _boundaryPortSection(L10N l10n, Module? module, String portName) {
  final port = module?.ports[portName];
  return CruxInspectorSection(
    title: l10n.inspectorPortHeader,
    children: <Widget>[
      CruxInspectorValueRow(
        label: l10n.inspectorFieldInstance,
        value: '(boundary)',
      ),
      CruxInspectorValueRow(label: 'port', value: portName),
      if (port != null) ...<Widget>[
        CruxInspectorValueRow(
          label: l10n.inspectorFieldDirection,
          value: port.direction.name,
        ),
        CruxInspectorValueRow(
          label: l10n.inspectorFieldWidth,
          value: '${port.width}',
        ),
        // A structure or array port of a netlist exported by ROHD.
        if (module?.nets[portName]?.attributes[rohdTypeAttribute]
            case final type?)
          CruxInspectorValueRow(
            label: l10n.inspectorFieldRohdType,
            value: type,
          ),
      ],
    ],
  );
}

/// The wire: its net, driver and sinks, one row per sink. The rows are a
/// [CruxInspectorListSection], so only the rows in view are built: clicking
/// the clock net of a flattened SoC selects a net whose fanout is the whole
/// design.
Widget? _wireSection(
  L10N l10n,
  SchematicGraph schematic,
  Module? module,
  SelectedElementWire wire,
) {
  final edge = schematic.edges.where((e) => e.id == wire.edgeId).firstOrNull;
  if (edge == null) return null;
  final sinkIds =
      schematic.edges
          .where((e) => e.netId == wire.netId && e.id != wire.edgeId)
          .map((e) => e.targetPortId)
          .toSet()
        ..add(edge.targetPortId);
  final netName = module == null ? null : _netNameIn(module, wire.netId);
  final rohdType = netName == null
      ? null
      : module?.nets[netName]?.attributes[rohdTypeAttribute];
  final fixed = <Widget>[
    if (netName != null)
      CruxInspectorValueRow(label: l10n.inspectorFieldNet, value: netName),
    if (rohdType != null)
      CruxInspectorValueRow(
        label: l10n.inspectorFieldRohdType,
        value: rohdType,
      ),
    CruxInspectorValueRow(
      label: l10n.inspectorFieldNetId,
      value: '${wire.netId}',
    ),
    CruxInspectorValueRow(
      label: l10n.inspectorFieldDriver,
      value: edge.sourcePortId,
    ),
  ];
  final sinks = sinkIds.toList(growable: false);
  return CruxInspectorListSection(
    title: l10n.inspectorWireHeader,
    itemCount: fixed.length + sinks.length,
    itemBuilder: (context, index) {
      if (index < fixed.length) return fixed[index];
      final sinkIndex = index - fixed.length;
      // The label column names the sinks on the first one only, so the
      // stacked rows read as one list.
      return CruxInspectorValueRow(
        label: sinkIndex == 0 ? l10n.inspectorFieldSinks : '',
        value: sinks[sinkIndex],
      );
    },
  );
}

String? _netNameIn(Module mod, int netId) {
  for (final net in mod.nets.values) {
    for (final bit in net.bits) {
      final dyn = bit.toJson();
      if (dyn is int && dyn == netId) return net.name;
    }
  }
  return null;
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
