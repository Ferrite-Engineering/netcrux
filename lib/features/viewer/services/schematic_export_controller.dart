// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_license/crux_license.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_telemetry/crux_telemetry.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/core/license/netcrux_edu_export_mark.dart';
import 'package:netcrux/domain/enums/netcrux_export_kind.dart';
import 'package:netcrux/domain/models/schematic/schematic_value_label.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/domain/models/trace/trace_palette.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/overlay/providers/net_overlay_providers.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/features/viewer/rendering/fanout_summary_labels.dart';
import 'package:netcrux/features/viewer/services/svg_export_palette_from_theme.dart';
import 'package:netcrux/features/viewer/symbols/cell_symbol_svg_source_provider.dart';
import 'package:netcrux/features/waveform_values/waveform_values_providers.dart';
import 'package:netcrux/features/waveform_values/waveform_values_session.dart';
import 'package:netcrux/features/waveform_values/waveform_values_toggle.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/export/raster_edu_mark.dart';
import 'package:netcrux/services/export/scope_render.dart';
import 'package:netcrux/services/export/svg_exporter.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// Resolves the destination path for an export whose suggested file name
/// is [defaultName]. Returns `null` when the user cancels.
typedef SaveLocationPicker = Future<String?> Function(String defaultName);

/// Coordinates the three schematic export flavors (PNG, SVG, JSON).
///
/// PNG comes from the `RenderRepaintBoundary` wrapping the canvas;
/// SVG is generated programmatically from the laid-out graph; JSON
/// re-emits the slice of the underlying Yosys netlist that the
/// current scope covers.
///
/// All three flows pop the OS save-file dialog and surface success /
/// failure as a toast so the user has a clear signal that the
/// export landed (or didn't).
///
/// Under an educational licence the two pictures, PNG and SVG, carry the
/// licence's non-commercial mark in their bottom-right corner
/// ([netcruxEduExportMark]). The JSON slice is data a tool reads back and
/// is never marked.
///
/// Reads through a [ProviderContainer] rather than a [WidgetRef] so
/// callers from outside the tab widget tree (the workspace-screen
/// command dispatcher) can pass the active tab's container — every
/// per-tab provider (graph, hierarchy, netlist) round-trips
/// correctly.
class SchematicExportController {
  /// Creates an export controller.
  ///
  /// [pickSavePath] defaults to the platform save dialog; tests inject a
  /// resolver so the three export flows can be driven end-to-end without
  /// a `file_picker` static that no test can stand in for (the same
  /// injectable-picker seam `ColorThemeSection` uses).
  SchematicExportController({
    required this.container,
    required this.context,
    required this.l10n,
    required this.canvasKey,
    SaveLocationPicker? pickSavePath,
  }) : _pickSavePathOverride = pickSavePath;

  /// Tab-scoped container the controller reads through.
  final ProviderContainer container;

  /// Where the result toasts are shown. Checked for `mounted` before each
  /// one, since an export outlives the picker's await.
  final BuildContext context;

  /// Localized strings.
  final L10N l10n;

  /// Global key on the `RepaintBoundary` wrapping the canvas. The PNG
  /// path turns its render object into an image. May be `null` when
  /// the export is dispatched from a context that doesn't have access
  /// to the canvas widget (e.g. before the active tab's content has
  /// been mounted) — the PNG flow surfaces a clear "canvas not
  /// mounted" snackbar in that case.
  final GlobalKey? canvasKey;

  final SaveLocationPicker? _pickSavePathOverride;

  /// Exports the current canvas as PNG via [RenderRepaintBoundary.toImage].
  Future<void> exportPng() async {
    // Capture the render object before any async gap so we don't carry
    // BuildContext across the picker await.
    final ctx = canvasKey?.currentContext;
    if (ctx == null) {
      _fail('canvas not mounted');
      return;
    }
    final boundary = ctx.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      _fail('canvas not a RepaintBoundary');
      return;
    }
    final path = await _pickSavePath('schematic.png');
    if (path == null) return;
    try {
      const pixelRatio = 2.0;
      final captured = await boundary.toImage(pixelRatio: pixelRatio);
      final mark = _eduMark();
      final image = mark == null
          ? captured
          : await stampEduExportMark(captured, mark, pixelRatio: pixelRatio);
      if (!identical(image, captured)) captured.dispose();
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        _fail('image encode failed');
        return;
      }
      await File(path).writeAsBytes(byteData.buffer.asUint8List());
      _success(NetcruxExportKind.png, path);
    } on Object catch (e) {
      _fail(e.toString());
    }
  }

  /// Exports the current canvas as SVG using [SvgExporter]: the canvas's
  /// symbols, custom ones included ([cellSymbolSvgSourceProvider]), in the
  /// active theme's colours.
  Future<void> exportSvg() async {
    // Read the theme before the picker's await, as [exportPng] captures its
    // render object.
    final palette = svgExportPaletteFromTheme(Theme.of(context));
    final dark = Theme.of(context).brightness == Brightness.dark;
    final path = await _pickSavePath('schematic.svg');
    if (path == null) return;
    try {
      final laidOut = container.read(currentLaidOutGraphProvider).value;
      if (laidOut == null || laidOut.isEmpty) {
        _fail('no graph to export');
        return;
      }
      // The design names every group carries, as `netcrux render` writes
      // them, so a tool reads either export back the same way.
      final model = container.read(loadedNetlistProvider).value;
      final node = container.read(hierarchyTreeProvider).selected;
      // The values from WaveCrux the canvas shows, with the time they are
      // for, so the picture says what instant it is of.
      final values = container.read(waveformValuesProvider);
      final shown = values.status == WaveformValuesStatus.shown;
      final svg = const SvgExporter().toSvg(
        laidOut,
        customSymbols: container.read(cellSymbolSvgSourceProvider),
        palette: palette,
        eduMark: _eduMark(),
        names: model == null || node == null
            ? SvgExportNames.none
            : svgExportNamesFor(model, node),
        fanoutLabel: (summary) => fanoutSummaryLabel(summary, l10n),
        traces: svgExportTracesOf(
          container.read(traceOverlayProvider),
          dark: dark,
        ),
        valueLabels: shown ? values.labels : const <SchematicValueLabel>[],
        valueCaption: shown
            ? l10n.exportWaveformValuesCaption(
                waveformTimeText(l10n, values.time!),
              )
            : null,
        // The overlay files' marks on this scope, as the canvas draws them.
        overlay:
            container.read(netOverlayScopeMarksProvider) ??
            NetOverlayScopeMarks.empty,
      );
      await File(path).writeAsString(svg);
      _success(NetcruxExportKind.svg, path);
    } on Object catch (e) {
      _fail(e.toString());
    }
  }

  /// Exports the current scope's portion of the Yosys netlist as JSON.
  Future<void> exportJson() async {
    final path = await _pickSavePath('schematic.json');
    if (path == null) return;
    try {
      final model = container.read(loadedNetlistProvider).value;
      final node = container.read(hierarchyTreeProvider).selected;
      if (model == null || node == null) {
        _fail('no design loaded');
        return;
      }
      final module = node.resolve(model);
      if (module == null) {
        _fail('scope not resolved');
        return;
      }
      final slice = <String, Object?>{
        'creator': model.creator,
        'modules': <String, Object?>{
          module.name: module.toJson(),
        },
      };
      const encoder = JsonEncoder.withIndent('  ');
      await File(path).writeAsString(encoder.convert(slice));
      _success(NetcruxExportKind.json, path);
    } on Object catch (e) {
      _fail(e.toString());
    }
  }

  /// The traces of [overlay] an SVG export draws in their colours: each
  /// trace, in its palette slot's colour on a [dark] or light canvas, when
  /// several are on show; none for one trace or none, which the export has
  /// always drawn plain.
  @visibleForTesting
  static List<SvgExportTrace> svgExportTracesOf(
    TraceOverlay overlay, {
    required bool dark,
  }) {
    if (!overlay.hasSeveralTraces) return const <SvgExportTrace>[];
    return <SvgExportTrace>[
      for (final layer in overlay.layers)
        SvgExportTrace(
          color: traceCssColor(layer.colorSlot, dark: dark),
          cellIds: layer.members.highlightedCellIds,
          edgeIds: layer.members.highlightedEdgeIds,
        ),
    ];
  }

  /// The educational-licence mark for a picture export, or `null` for every
  /// other tier. Read at export time: the licence can change while the app
  /// runs.
  String? _eduMark() =>
      netcruxEduExportMark(container.read(licenseStatusProvider));

  Future<String?> _pickSavePath(String defaultName) async {
    final override = _pickSavePathOverride;
    if (override != null) return await override(defaultName);
    return await FilePicker.saveFile(
      // file_picker 12 requires bytes & writes the file; pass empty so it
      // only returns the chosen path and we write the slice JSON ourselves.
      bytes: Uint8List(0),
      dialogTitle: defaultName.endsWith('.json')
          ? l10n.exportDialogJsonTitle
          : l10n.exportDialogSaveTitle,
      fileName: defaultName,
      lockParentWindow: true,
    );
  }

  void _success(NetcruxExportKind kind, String path) {
    // Only the three flows that actually wrote a file reach here — a cancelled
    // picker, an unmounted canvas and an encode failure all return before it,
    // so `export.completed` means completed. `path` is used for the snackbar
    // and nothing else; the event carries the format token and no path.
    container
        .read(telemetryServiceProvider)
        .record(
          TelemetryEvent(
            'export.completed',
            properties: <String, Object?>{'kind': telemetryEnumToken(kind)},
          ),
        );
    if (context.mounted) {
      showCruxInfoSnack(context, l10n.exportSuccessMessage(path));
    }
  }

  void _fail(String reason) {
    if (context.mounted) {
      showCruxErrorSnack(context, l10n.exportFailureMessage(reason));
    }
  }
}
