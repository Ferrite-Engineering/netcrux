// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/boundary_port_label.dart';
import 'package:netcrux/domain/models/schematic/cone_frame_metrics.dart';
import 'package:netcrux/domain/models/schematic/exported_cell_symbol.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/pin_tie.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_value_label.dart';
import 'package:netcrux/domain/models/schematic/symbol_shapes.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// The colours an SVG export is drawn in, as CSS colour strings: the canvas
/// theme roles each mark takes its colour from.
@immutable
class SvgExportPalette {
  /// Creates a palette.
  const SvgExportPalette({
    required this.background,
    required this.body,
    required this.stroke,
    required this.label,
    required this.wire,
    required this.port,
    required this.pin,
    required this.undriven,
  });

  /// The dark palette an export without a theme is drawn in.
  static const SvgExportPalette dark = SvgExportPalette(
    background: '#1A1A1A',
    body: '#2B2B2B',
    stroke: '#E0E0E0',
    label: '#E0E0E0',
    wire: '#9AA0A6',
    port: '#FFB627',
    pin: '#FFB627',
    undriven: '#F2B8B5',
  );

  /// The colours of the app's dark theme (`NetcruxTheme.dark()` through
  /// `svgExportPaletteFromTheme`), for a renderer with no Flutter theme to
  /// read: the headless `netcrux render`. A test holds them to the theme.
  static const SvgExportPalette netcruxDark = SvgExportPalette(
    background: '#17130B',
    body: '#39342B',
    stroke: '#EBE1D4',
    label: '#EBE1D4',
    wire: '#D0C5B4',
    port: '#B1CFA9',
    pin: '#EAC16C',
    undriven: '#FFB4AB',
  );

  /// The colours of the app's light theme (`NetcruxTheme.light()`), as
  /// [netcruxDark] is of the dark one.
  static const SvgExportPalette netcruxLight = SvgExportPalette(
    background: '#FFF8F2',
    body: '#EBE1D4',
    stroke: '#1F1B13',
    label: '#1F1B13',
    wire: '#4D4639',
    port: '#4A6546',
    pin: '#785A0B',
    undriven: '#BA1A1A',
  );

  /// The canvas background (`surface`); also the backing behind labels.
  final String background;

  /// Symbol body fill (`surfaceContainerHighest`).
  final String body;

  /// Symbol outline (`onSurface`).
  final String stroke;

  /// Label text (`onSurface`).
  final String label;

  /// Wires and constant pin stubs (`onSurfaceVariant`).
  final String wire;

  /// Module ports (`tertiary`).
  final String port;

  /// Cell pin dots (`primary`).
  final String pin;

  /// Undriven pin dots and stubs (`error`).
  final String undriven;
}

/// The design names an SVG export writes on its groups, so a tool can read
/// the drawing back without its geometry.
///
/// Every frame, cell, module port and net is one `<g>` with three
/// attributes: `data-path`, its hierarchical name (`top.u_core.u_alu`);
/// `data-driver`, the pins that drive it (`top.u_core.u_alu.Y`, or a module
/// port `top.u_core.a`), every distinct driver of a bus's bits in bit order
/// (least significant first) separated by spaces, empty when nothing drives
/// it in the drawing or the group is a frame or a cell; and `data-model`,
/// the module or cell type it
/// belongs to (a cell's type, the scope's module for a frame, a port or a
/// net).
@immutable
class SvgExportNames {
  /// Names under the hierarchical [scope] path, with [nets] naming each
  /// Yosys bit id the drawing's wires carry.
  const SvgExportNames({this.scope = '', this.nets = const <int, String>{}});

  /// No design names: every path is the drawing's own id.
  static const SvgExportNames none = SvgExportNames();

  /// The scope's hierarchical path, which every other path starts with;
  /// empty when unknown.
  final String scope;

  /// The net of the scope each bit id belongs to, by its name in the scope.
  final Map<int, String> nets;

  /// The hierarchical path of [leaf], a name in the scope.
  String path(String leaf) => scope.isEmpty ? leaf : '$scope.$leaf';

  /// The hierarchical path of the pin [pinId] names: a module port
  /// (`port:<name>`) or a cell pin (`<cell>:<pin>`).
  String pinPath(String pinId) {
    if (pinId.startsWith('port:')) return path(pinId.substring(5));
    final cell = cellIdOfPinId(pinId);
    if (cell == null) return path(pinId);
    return path('$cell.${pinId.substring(cell.length + 1)}');
  }

  /// The hierarchical path of the net carrying bit [netId].
  String netPath(int netId) => path(nets[netId] ?? '\$$netId');
}

/// One trace an export draws in its own colour, over the drawing: one of
/// several traces on show in the app, or one of several `--cone` targets of
/// `netcrux render` in the same scope.
@immutable
class SvgExportTrace {
  /// A trace in CSS colour [color] reaching [cellIds] and the wires
  /// [edgeIds] (layout edge ids).
  const SvgExportTrace({
    required this.color,
    this.cellIds = const <String>{},
    this.edgeIds = const <String>{},
  });

  /// The trace's colour, `#RRGGBB`.
  final String color;

  /// The cells it reaches.
  final Set<String> cellIds;

  /// The wires it lights.
  final Set<String> edgeIds;
}

/// One frame of a [SvgExporter.toDocument] document: a laid-out scope, or
/// part of one, its design [names], and the [heading] written above it.
@immutable
class SvgExportFrame {
  /// A frame drawing [graph].
  const SvgExportFrame({
    required this.graph,
    this.names = SvgExportNames.none,
    this.heading,
    this.traces = const <SvgExportTrace>[],
    this.overlay = NetOverlayScopeMarks.empty,
  });

  /// What the frame draws.
  final LaidOutGraph graph;

  /// The names its groups carry.
  final SvgExportNames names;

  /// The line above it, or none.
  final String? heading;

  /// The traces drawn over it in their colours ([SvgExporter.writeFrame]).
  final List<SvgExportTrace> traces;

  /// The overlay files' marks on its scope.
  final NetOverlayScopeMarks overlay;
}

/// Produces an SVG document representing a [LaidOutGraph].
///
/// Pure function: no I/O, no Flutter. Used by the export controller when the
/// user picks Export as SVG and by `netcrux render`
/// (`lib/headless/render_command.dart`). Draws what
/// the canvas draws at detail zoom: each cell's symbol from the same shape
/// description the canvas painters use (`symbol_shapes.dart`), or its custom
/// symbol artwork; cell labels, pin dots and constant or undriven pin stubs;
/// the wires; and the module ports with their names.
class SvgExporter {
  /// Creates an exporter.
  const SvgExporter();

  /// Font size of cell, pin and module port labels (the canvas's
  /// `labelSmall`).
  static const double labelFontSize = 11;

  /// Inset of the educational-licence mark from the bottom-right corner.
  static const double eduMarkMargin = 6;

  /// The educational-licence mark: right-aligned on [right], its baseline's
  /// descent on [bottom], over a stroke of the background colour.
  static void _writeEduMark(
    StringBuffer buffer,
    String mark, {
    required double right,
    required double bottom,
    required SvgExportPalette palette,
  }) {
    buffer.writeln(
      '  <text class="edu-mark" x="${_n(right)}" y="${_n(bottom)}" '
      'font-family="sans-serif" font-size="${_n(labelFontSize)}" '
      'fill="${palette.label}" stroke="${palette.background}" '
      'stroke-width="3" paint-order="stroke" opacity="0.85" '
      'text-anchor="end" dominant-baseline="text-after-edge">'
      '${_escape(mark)}</text>',
    );
  }

  /// Serializes [graph] into a self-contained SVG document.
  ///
  /// With a [frame] (layout coordinates) the document shows that part of the
  /// layout, its size the frame's, and its background covers the frame.
  /// Without one it is sized to the layout bounds from the origin, as the
  /// Save as SVG export has always written it.
  ///
  /// [customSymbols] gives the artwork of cells with a custom symbol; every
  /// other cell draws the built-in symbol for its kind. [palette] colours the
  /// drawing.
  ///
  /// [eduMark], when given, is written as the document's last element: one
  /// small `<text class="edu-mark">` in the bottom-right corner, outlined in
  /// the background colour so it reads over a wire. The export controller
  /// passes the educational licence's mark and `null` for every other tier.
  ///
  /// The drawing is one frame ([writeFrame]), whose groups carry the design
  /// names [names] gives.
  ///
  /// [fanoutLabel] words each summary box of a high-fanout net
  /// (`DFF ×812`); the export controller passes the canvas's localized
  /// label, a script the English fallback.
  ///
  /// [traces] are drawn over the drawing in their colours (see
  /// [writeFrame]); the export controller passes the traces on show when
  /// there are several, none otherwise.
  ///
  /// [valueLabels] are the values at the WaveCrux cursor the canvas draws
  /// (View > Show Values from WaveCrux), each a `<text class="value-label">`
  /// in the same place, outlined in the background colour as the canvas
  /// backs it; [valueCaption] says what time they are for, as a
  /// `<text class="value-caption">` in the top-left corner. The export
  /// controller passes them only while values are shown; the headless
  /// `netcrux render` has no peer and passes neither.
  ///
  /// [overlay] holds the overlay files' marks on this scope; with none the
  /// document is byte for byte what it was before overlays existed.
  String toSvg(
    LaidOutGraph graph, {
    BoundingBox? frame,
    CellSymbolSvgSource customSymbols = noCellSymbolSvg,
    SvgExportPalette palette = SvgExportPalette.dark,
    String? eduMark,
    SvgExportNames names = SvgExportNames.none,
    String Function(FanoutSummary summary) fanoutLabel =
        fanoutSummaryFallbackLabel,
    List<SvgExportTrace> traces = const <SvgExportTrace>[],
    List<SchematicValueLabel> valueLabels = const <SchematicValueLabel>[],
    String? valueCaption,
    NetOverlayScopeMarks overlay = NetOverlayScopeMarks.empty,
  }) {
    final bounds = graph.layout.bounds;
    final x = frame?.x ?? 0;
    final y = frame?.y ?? 0;
    final width = frame?.width ?? bounds.width;
    final height = frame?.height ?? bounds.height;
    final viewBox = frame == null
        ? '0 0 ${_n(width)} ${_n(height)}'
        : '${_n(x)} ${_n(y)} ${_n(width)} ${_n(height)}';
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'width="${_n(width)}" '
        'height="${_n(height)}" '
        'viewBox="$viewBox">',
      )
      ..writeln(
        frame == null
            ? '  <rect width="100%" height="100%" '
                  'fill="${palette.background}" />'
            : '  <rect x="${_n(x)}" '
                  'y="${_n(y)}" '
                  'width="${_n(width)}" '
                  'height="${_n(height)}" fill="${palette.background}" />',
      );

    writeFrame(
      buffer,
      graph,
      names: names,
      customSymbols: customSymbols,
      palette: palette,
      fanoutLabel: fanoutLabel,
      traces: traces,
      overlay: overlay,
    );

    // Values at the WaveCrux cursor, over the wires, as the canvas draws them.
    for (final label in valueLabels) {
      buffer.writeln(
        '  <text class="value-label" '
        'x="${_n(label.x + SchematicValueLabel.gap)}" '
        'y="${_n(label.y - SchematicValueLabel.gap)}" '
        'font-family="sans-serif" font-size="${_n(labelFontSize)}" '
        'fill="${palette.label}" stroke="${palette.background}" '
        'stroke-width="3" paint-order="stroke" '
        'text-anchor="start" dominant-baseline="text-after-edge">'
        '${_escape(label.text)}</text>',
      );
    }
    if (valueCaption != null) {
      buffer.writeln(
        '  <text class="value-caption" x="${_n(x + eduMarkMargin)}" '
        'y="${_n(y + eduMarkMargin)}" '
        'font-family="sans-serif" font-size="${_n(labelFontSize)}" '
        'fill="${palette.label}" stroke="${palette.background}" '
        'stroke-width="3" paint-order="stroke" '
        'text-anchor="start" dominant-baseline="text-before-edge">'
        '${_escape(valueCaption)}</text>',
      );
    }

    if (eduMark != null) {
      _writeEduMark(
        buffer,
        eduMark,
        right: x + width - eduMarkMargin,
        bottom: y + height - eduMarkMargin,
        palette: palette,
      );
    }

    buffer.writeln('</svg>');
    return buffer.toString();
  }

  /// Writes [graph] to [buffer] as one `<g class="frame">`: its cells, wires
  /// and module ports, each a group named by [names] (see [SvgExportNames]),
  /// in layout coordinates moved by [transform] when given (an SVG
  /// `transform` value, for a document of several frames). A net with summary
  /// boxes ([NetlistLayout.fanoutSummaries]) is drawn dashed, and each box is
  /// worded by [fanoutLabel].
  ///
  /// [traces], when given, are drawn last, in one `<g class="traces">`, as
  /// the canvas draws several traces: a wire one trace lights in that
  /// trace's colour, a wire several light striped in their colours (one
  /// dashed polyline per colour, each dash offset by the ones before), a cell
  /// one trace reaches outlined in its colour, and a cell several reach
  /// outlined just outside its body in their colours in turn.
  ///
  /// The [overlay] marks are drawn last, over everything else
  /// ([_writeOverlay]).
  void writeFrame(
    StringBuffer buffer,
    LaidOutGraph graph, {
    SvgExportNames names = SvgExportNames.none,
    CellSymbolSvgSource customSymbols = noCellSymbolSvg,
    SvgExportPalette palette = SvgExportPalette.dark,
    String? transform,
    String Function(FanoutSummary summary) fanoutLabel =
        fanoutSummaryFallbackLabel,
    List<SvgExportTrace> traces = const <SvgExportTrace>[],
    NetOverlayScopeMarks overlay = NetOverlayScopeMarks.empty,
  }) {
    final module = graph.graph.moduleName;
    buffer.writeln(
      '  <g class="frame" '
      '${_dataAttributes(names.scope.isEmpty ? module : names.scope, '', module)}'
      '${transform == null ? '' : ' transform="$transform"'}>',
    );
    final outsideLabels = <(SchematicCell, NodePosition)>[];
    var customSymbolCount = 0;

    // A cone view's module frames, outer first, under what they hold: the
    // outline, the title, and each pin on the edge named just inside it.
    for (final module in graph.cone?.frames ?? const <ConeFrame>[]) {
      final pos = graph.layout.findNode(module.id);
      if (pos == null) continue;
      final b = pos.bounds;
      buffer.writeln(
        '  <rect class="cone-frame" x="${_n(b.x)}" y="${_n(b.y)}" '
        'width="${_n(b.width)}" height="${_n(b.height)}" fill="none" '
        'stroke="${palette.stroke}" stroke-width="1" />',
      );
      _writeText(
        buffer,
        module.title,
        x: b.x + ConeFrameMetrics.padding / 2,
        y:
            b.y +
            ConeFrameMetrics.padding / 2 +
            ConeFrameMetrics.titleHeight / 2,
        anchor: 'start',
        baseline: 'middle',
        fontSize: labelFontSize,
        fill: palette.label,
        cssClass: 'cone-frame-title',
        maxWidth: ConeFrameMetrics.titleMaxWidth,
      );
      for (final pin in module.pins) {
        final box = pos.ports[pin.id];
        if (box == null) continue;
        buffer.writeln(
          '  <rect class="cone-frame-pin" x="${_n(b.x + box.x)}" '
          'y="${_n(b.y + box.y)}" width="${_n(box.width)}" '
          'height="${_n(box.height)}" fill="${palette.port}" />',
        );
        final west = pin.side != SchematicPortSide.east;
        _writeText(
          buffer,
          pin.name,
          x: west
              ? b.x + ConeFrameMetrics.pinLabelGap
              : b.right - ConeFrameMetrics.pinLabelGap,
          y: b.y + box.y + box.height / 2,
          anchor: west ? 'start' : 'end',
          baseline: 'middle',
          fontSize: labelFontSize,
          fill: palette.label,
          cssClass: 'cone-frame-pin-label',
          maxWidth: BoundaryPortLabel.maxWidth,
        );
      }
    }

    // Cells: body, then label or pin names, then pin marks.
    for (final cell in graph.graph.cells) {
      final pos = graph.layout.findNode(cell.id);
      if (pos == null) continue;
      final box = pos.bounds;
      final custom = customSymbols(cell);
      if (custom is ExportedCellSymbolSvg) {
        _writeCustomSymbol(
          buffer,
          cell,
          box,
          custom.document,
          idPrefix: 'cs${customSymbolCount++}-',
          names: names,
        );
      } else {
        final shape = custom is ExportedCellSymbolUnrenderable
            ? genericBoxShape(box.width, box.height)
            : <SymbolPrimitive>[
                ...symbolShapeFor(
                  cell.kind,
                  box.width,
                  box.height,
                  clockAtPins: cell.hasClockPins,
                ),
                // A cell-library flip-flop's wedges, at its clock pins, as
                // the canvas draws them.
                if (graph.symbolCells[cell.id] == null)
                  ...clockWedgeShapes(cell, box.width, box.height, pos.ports),
              ];
        _writeShape(buffer, cell, box, shape, palette, names);
      }
      final anchoredPins = graph.symbolCells[cell.id];
      if (anchoredPins == null) {
        _writeText(
          buffer,
          cell.displayLabel,
          x: box.x + box.width / 2,
          y: box.y + box.height / 2,
          anchor: 'middle',
          baseline: 'middle',
          fontSize: labelFontSize,
          fill: palette.label,
          cssClass: 'cell-label',
          maxWidth: box.width - 8,
          elideStart: true,
        );
      } else {
        _writePinNames(buffer, cell, pos, anchoredPins, palette);
        outsideLabels.add((cell, pos));
      }
      _writePinMarks(buffer, cell, pos, palette);
    }

    // Edges, one group per net (every bit of a bus together), nets in the
    // order of their first wire. A net with a summary box is dashed, as on
    // the canvas: some of its sinks have no wire of their own.
    final drivers = _Drivers(graph.graph, names);
    final wiresOfNet = <String, List<String>>{};
    final bitsOfNet = <String, Set<int>>{};
    final dashedNets = graph.layout.dashedNetIds;
    for (final edge in graph.layout.edges) {
      if (edge.points.length < 2) continue;
      final pts = edge.points.map((p) => '${_n(p.x)},${_n(p.y)}').join(' ');
      final netId =
          netIdOfEdgeId(edge.id) ?? graph.graph.findEdge(edge.id)?.netId;
      final path = netId == null ? '' : names.netPath(netId);
      if (netId != null) (bitsOfNet[path] ??= <int>{}).add(netId);
      final dashes = netId != null && dashedNets.contains(netId)
          ? ' stroke-dasharray="${_n(kFanoutWireDash)} ${_n(kFanoutWireGap)}"'
          : '';
      (wiresOfNet[path] ??= <String>[]).add(
        '  <polyline points="$pts" fill="none" '
        'stroke="${palette.wire}" stroke-width="1.2" '
        'stroke-linecap="round"$dashes />',
      );
    }
    for (final MapEntry(key: path, value: wires) in wiresOfNet.entries) {
      final driver = drivers.ofBits(bitsOfNet[path] ?? const <int>{});
      buffer.writeln(
        '  <g class="net" ${_dataAttributes(path, driver, module)}>',
      );
      wires.forEach(buffer.writeln);
      buffer.writeln('  </g>');
    }

    // Summary boxes of the high-fanout nets, over their wires: a card
    // behind, the box in front with its label.
    for (final summary in graph.layout.fanoutSummaries) {
      final pos = graph.layout.findNode(summary.id);
      if (pos == null) continue;
      final b = pos.bounds;
      buffer.writeln(
        '  <g class="fanout-summary" data-net="${summary.netId}" '
        'data-count="${summary.count}">',
      );
      for (final (dx, dy) in const <(double, double)>[(3, -3), (0, 0)]) {
        buffer.writeln(
          '    <rect x="${_n(b.x + dx)}" y="${_n(b.y + dy)}" '
          'width="${_n(b.width)}" height="${_n(b.height)}" rx="3" '
          'fill="${palette.body}" stroke="${palette.wire}" '
          'stroke-width="1" />',
        );
      }
      buffer.writeln('  </g>');
      _writeText(
        buffer,
        fanoutLabel(summary),
        x: b.x + b.width / 2,
        y: b.y + b.height / 2,
        anchor: 'middle',
        baseline: 'middle',
        fontSize: labelFontSize,
        fill: palette.label,
        cssClass: 'fanout-label',
        maxWidth: b.width - 8,
      );
    }

    // Boundary ports, each named on the side its wire does not use.
    for (final port in graph.graph.boundaryPorts) {
      final pos = graph.layout.findNode(port.id);
      if (pos == null) continue;
      final b = pos.bounds;
      final driver = drivers.ofPort(port.id);
      buffer
        ..writeln(
          '  <g class="port" '
          '${_dataAttributes(names.path(port.name), driver, module)}>',
        )
        ..writeln(
          '  <rect x="${b.x}" y="${b.y}" '
          'width="${b.width}" '
          'height="${b.height}" '
          'fill="${palette.port}" />',
        );
      final west = BoundaryPortLabel.onWestIn(graph.graph, port);
      _writeText(
        buffer,
        port.name,
        x: west
            ? b.x - SchematicDetailMarks.boundaryLabelGap
            : b.right + SchematicDetailMarks.boundaryLabelGap,
        y: b.y + b.height / 2,
        anchor: west ? 'end' : 'start',
        baseline: 'middle',
        fontSize: labelFontSize,
        fill: palette.label,
        cssClass: 'port-label',
        maxWidth: BoundaryPortLabel.maxWidth,
      );
      buffer.writeln('  </g>');
    }

    // Labels of custom-symbol cells, outside the drawing and over the wires.
    for (final (cell, pos) in outsideLabels) {
      _writeOutsideLabel(buffer, graph, cell, pos, palette);
    }
    if (traces.isNotEmpty) _writeTraces(buffer, graph, traces);
    if (!overlay.isEmpty) _writeOverlay(buffer, graph, overlay, names, palette);
    buffer.writeln('  </g>');
  }

  /// Length of one colour's stripe on a wire or outline several traces
  /// share, as the canvas draws it (`kTraceStripeLength`).
  static const double traceStripeLength = 6;

  /// Gap between a cell several traces reach and its striped outline
  /// (`kTraceOutlineGap` on the canvas).
  static const double traceOutlineGap = 3;

  void _writeTraces(
    StringBuffer buffer,
    LaidOutGraph graph,
    List<SvgExportTrace> traces,
  ) {
    buffer.writeln('  <g class="traces">');
    // One mark per colour; several colours share the mark's length in
    // stripes, each colour's dashes starting where the previous colour's end.
    void stroke(String element, String attributes, List<String> colors) {
      if (colors.length == 1) {
        buffer.writeln(
          '  <$element class="trace" $attributes stroke="${colors.single}" />',
        );
        return;
      }
      const s = traceStripeLength;
      final gap = s * (colors.length - 1);
      for (var i = 0; i < colors.length; i++) {
        // Never `-0.00` for the first colour.
        final offset = i == 0 ? 0.0 : -s * i;
        buffer.writeln(
          '  <$element class="trace" $attributes stroke="${colors[i]}" '
          'stroke-dasharray="${_n(s)} ${_n(gap)}" '
          'stroke-dashoffset="${_n(offset)}" />',
        );
      }
    }

    for (final edge in graph.layout.edges) {
      if (edge.points.length < 2) continue;
      final colors = <String>[
        for (final t in traces)
          if (t.edgeIds.contains(edge.id)) t.color,
      ];
      if (colors.isEmpty) continue;
      final pts = edge.points.map((p) => '${_n(p.x)},${_n(p.y)}').join(' ');
      stroke(
        'polyline',
        'points="$pts" fill="none" stroke-width="2" '
            'stroke-linecap="${colors.length == 1 ? 'round' : 'butt'}"',
        colors,
      );
    }
    for (final cell in graph.graph.cells) {
      final colors = <String>[
        for (final t in traces)
          if (t.cellIds.contains(cell.id)) t.color,
      ];
      if (colors.isEmpty) continue;
      final pos = graph.layout.findNode(cell.id);
      if (pos == null) continue;
      final b = pos.bounds;
      final inset = colors.length == 1 ? 0.0 : traceOutlineGap;
      stroke(
        'rect',
        'x="${_n(b.x - inset)}" y="${_n(b.y - inset)}" '
            'width="${_n(b.width + 2 * inset)}" '
            'height="${_n(b.height + 2 * inset)}" fill="none" '
            'stroke-width="${colors.length == 1 ? '2' : '2.5'}"',
        colors,
      );
    }
    buffer.writeln('  </g>');
  }

  /// The colour of a severity badge, and of a mark with a severity and no
  /// colour of its own.
  static String overlaySeverityColor(NetOverlaySeverity severity) =>
      switch (severity) {
        NetOverlaySeverity.error => '#d62728',
        NetOverlaySeverity.warning => '#ff7f0e',
        NetOverlaySeverity.info => '#1f77b4',
      };

  /// The colour of a mark that sets a width and neither a colour nor a
  /// severity.
  static const String overlayDefaultColor = '#1f77b4';

  /// The stroke width of a mark that sets none.
  static const double overlayDefaultWidth = 2.5;

  /// How far a cell's overlay outline sits outside its body: beyond the
  /// selection accent, so a marked, selected cell shows both.
  static const double overlayCellInset = 4;

  /// The radius of a severity badge.
  static const double overlayBadgeRadius = 5;

  /// `#rrggbb` and, when [argb] is not opaque, the opacity attribute
  /// [opacityName] with the alpha byte's value.
  static String _overlayPaint(String name, String opacityName, int argb) {
    final rgb = (argb & 0xffffff).toRadixString(16).padLeft(6, '0');
    final alpha = (argb >> 24) & 0xff;
    return '$name="#$rgb"'
        '${alpha == 0xff ? '' : ' $opacityName="${_n(alpha / 255)}"'}';
  }

  /// The stroke of [look]: its colour, else its severity's, else (when it
  /// sets a width) the default; null when it asks for no outline.
  static String? _overlayStroke(NetOverlayLook look) {
    final width = 'stroke-width="${_n(look.width ?? overlayDefaultWidth)}"';
    final color = look.color;
    if (color != null) {
      return '${_overlayPaint('stroke', 'stroke-opacity', color)} $width';
    }
    final severity = look.severity;
    if (severity != null) {
      return 'stroke="${overlaySeverityColor(severity)}" $width';
    }
    if (look.width != null) return 'stroke="$overlayDefaultColor" $width';
    return null;
  }

  /// The overlay files' [marks] on [graph]: one `<g class="overlay">`, and
  /// in it one `<g class="overlay-mark">` per marked element (cells, module
  /// ports, pins, then nets) with its kind, path and severity, holding the
  /// outline or wires in the mark's colours, its label and its badge.
  void _writeOverlay(
    StringBuffer buffer,
    LaidOutGraph graph,
    NetOverlayScopeMarks marks,
    SvgExportNames names,
    SvgExportPalette palette,
  ) {
    buffer.writeln('  <g class="overlay">');
    void open(String kind, String path, NetOverlayLook look) {
      final severity = look.severity;
      buffer.writeln(
        '  <g class="overlay-mark" data-kind="$kind" '
        'data-path="${_escape(path)}"'
        '${severity == null ? '' : ' data-severity="${severity.name}"'}>',
      );
    }

    void decorate(NetOverlayLook look, double right, double top) {
      final label = look.label;
      if (label != null) {
        _writeText(
          buffer,
          label,
          x: right,
          y: top - 3,
          anchor: 'end',
          baseline: 'text-after-edge',
          fontSize: labelFontSize,
          fill: palette.label,
          cssClass: 'overlay-label',
        );
      }
      final severity = look.severity;
      if (severity != null) {
        buffer.writeln(
          '    <circle class="overlay-badge" cx="${_n(right)}" '
          'cy="${_n(top)}" r="${_n(overlayBadgeRadius)}" '
          'fill="${overlaySeverityColor(severity)}" '
          'stroke="${palette.background}" stroke-width="1.5" />',
        );
      }
    }

    void box(String kind, String path, NodePosition pos, NetOverlayLook look) {
      const inset = overlayCellInset;
      final b = pos.bounds;
      open(kind, path, look);
      final stroke = _overlayStroke(look);
      final fill = look.fill;
      if (stroke != null || fill != null) {
        buffer.writeln(
          '    <rect x="${_n(b.x - inset)}" y="${_n(b.y - inset)}" '
          'width="${_n(b.width + 2 * inset)}" '
          'height="${_n(b.height + 2 * inset)}" '
          '${fill == null ? 'fill="none"' : _overlayPaint('fill', 'fill-opacity', fill)}'
          '${stroke == null ? '' : ' $stroke'} />',
        );
      }
      decorate(look, b.x + b.width + inset, b.y - inset);
      buffer.writeln('  </g>');
    }

    for (final MapEntry(key: id, value: look) in marks.cells.entries) {
      final pos = graph.layout.findNode(id);
      if (pos != null) box('cell', names.path(id), pos, look);
    }
    for (final MapEntry(key: id, value: look) in marks.ports.entries) {
      final pos = graph.layout.findNode(id);
      if (pos != null) {
        box('port', names.path(id.substring('port:'.length)), pos, look);
      }
    }
    for (final MapEntry(key: id, value: look) in marks.pins.entries) {
      final cell = cellIdOfPinId(id);
      final pos = cell == null ? null : graph.layout.findNode(cell);
      final pin = pos?.ports[id];
      if (pos == null || pin == null) continue;
      final cx = pos.bounds.x + pin.x + pin.width / 2;
      final cy = pos.bounds.y + pin.y + pin.height / 2;
      open('pin', names.pinPath(id), look);
      final color = look.color;
      final paint = color != null
          ? _overlayPaint('fill', 'fill-opacity', color)
          : 'fill="${look.severity == null ? overlayDefaultColor : overlaySeverityColor(look.severity!)}"';
      buffer.writeln(
        '    <circle cx="${_n(cx)}" cy="${_n(cy)}" '
        'r="${_n(look.width ?? overlayDefaultWidth + 1)}" $paint />',
      );
      decorate(look, cx + overlayBadgeRadius, cy - overlayBadgeRadius);
      buffer.writeln('  </g>');
    }
    // Nets: every marked wire of one net in one group, nets in the order of
    // their first wire, as the drawing's own net groups are.
    final wiresOf = <String, List<(EdgeRoute, NetOverlayLook)>>{};
    for (final edge in graph.layout.edges) {
      if (edge.points.length < 2) continue;
      final netId =
          netIdOfEdgeId(edge.id) ?? graph.graph.findEdge(edge.id)?.netId;
      final look = netId == null ? null : marks.nets[netId];
      if (look == null) continue;
      (wiresOf[names.netPath(netId!)] ??= <(EdgeRoute, NetOverlayLook)>[]).add((
        edge,
        look,
      ));
    }
    for (final MapEntry(key: path, value: wires) in wiresOf.entries) {
      final look = wires.first.$2;
      open('net', path, look);
      for (final (edge, look) in wires) {
        final stroke =
            _overlayStroke(look) ??
            'stroke="$overlayDefaultColor" '
                'stroke-width="${_n(overlayDefaultWidth)}"';
        final pts = edge.points.map((p) => '${_n(p.x)},${_n(p.y)}').join(' ');
        buffer.writeln(
          '    <polyline points="$pts" fill="none" $stroke '
          'stroke-linecap="round" />',
        );
      }
      final first = wires.first.$1.points;
      final a = first[0];
      final b = first[1];
      decorate(look, (a.x + b.x) / 2, (a.y + b.y) / 2);
      buffer.writeln('  </g>');
    }
    buffer.writeln('  </g>');
  }

  /// Space around and between the parts of a [toDocument] document.
  static const double documentPadding = 16;

  /// Room kept around each frame's layout in a [toDocument] document, for
  /// the names beside the module ports at its edge.
  static const double documentFrameMargin = 24;

  /// Serializes several [frames] into one SVG document, top to bottom in the
  /// order given, each as [writeFrame] draws it, with an optional [title]
  /// above them, a [legend] below them and a [caption] last.
  ///
  /// Each frame shows its whole layout with [documentFrameMargin] around it,
  /// under its [SvgExportFrame.heading] when it has one. The legend, when
  /// given, names the marks (module port, pin, undriven pin, constant input)
  /// and then lists its own lines (what each frame shows). The caption may
  /// hold several lines, split at `\n`.
  ///
  /// [legendColors] gives the legend line at the same index a swatch in
  /// that CSS colour, a short wire as the trace is drawn, before its text: a
  /// line that names a trace drawn in its own colour. A line with no entry,
  /// or a `null` one, has no swatch.
  String toDocument(
    List<SvgExportFrame> frames, {
    String? title,
    String? caption,
    List<String>? legend,
    List<String?> legendColors = const <String?>[],
    CellSymbolSvgSource customSymbols = noCellSymbolSvg,
    SvgExportPalette palette = SvgExportPalette.dark,
  }) {
    const pad = documentPadding;
    const headingSize = 12.0;
    const titleSize = 16.0;
    const row = 16.0;
    final body = StringBuffer();
    var y = pad;
    var width = 0.0;
    void wider(double w) {
      if (w > width) width = w;
    }

    if (title != null) {
      _writeText(
        body,
        title,
        x: pad,
        y: y,
        anchor: 'start',
        baseline: 'hanging',
        fontSize: titleSize,
        fill: palette.label,
        cssClass: 'title',
      );
      wider(estimateTextWidth(title, titleSize));
      y += titleSize + pad / 2;
    }
    for (final frame in frames) {
      final heading = frame.heading;
      if (heading != null) {
        _writeText(
          body,
          heading,
          x: pad,
          y: y,
          anchor: 'start',
          baseline: 'hanging',
          fontSize: headingSize,
          fill: palette.label,
          cssClass: 'frame-label',
        );
        wider(estimateTextWidth(heading, headingSize));
        y += headingSize + pad / 4;
      }
      final b = frame.graph.layout.bounds;
      final left = b.x - documentFrameMargin;
      final top = b.y - documentFrameMargin;
      writeFrame(
        body,
        frame.graph,
        names: frame.names,
        customSymbols: customSymbols,
        palette: palette,
        transform: 'translate(${_n(pad - left)},${_n(y - top)})',
        traces: frame.traces,
        overlay: frame.overlay,
      );
      wider(b.width + 2 * documentFrameMargin);
      y += b.height + 2 * documentFrameMargin + pad;
    }
    if (legend != null) {
      body.writeln('  <g class="legend">');
      final keys = <(String, String)>[
        (
          '<rect x="${_n(pad)}" y="${_n(y + 4)}" width="8.00" height="8.00" '
              'fill="${palette.port}" />',
          'module port',
        ),
        (
          '<circle cx="${_n(pad + 4)}" cy="${_n(y + row + 8)}" '
              'r="${_n(SchematicDetailMarks.pinDotRadius)}" '
              'fill="${palette.pin}" />',
          'pin',
        ),
        (
          '<circle cx="${_n(pad + 4)}" cy="${_n(y + 2 * row + 8)}" '
              'r="${_n(SchematicDetailMarks.undrivenRingRadius)}" '
              'fill="none" stroke="${palette.undriven}" '
              'stroke-width="${_n(SchematicDetailMarks.undrivenStubWidth)}" />',
          'undriven pin',
        ),
        (
          '<line x1="${_n(pad)}" y1="${_n(y + 3 * row + 8)}" '
              'x2="${_n(pad + 8)}" y2="${_n(y + 3 * row + 8)}" '
              'stroke="${palette.wire}" '
              'stroke-width="${_n(SchematicDetailMarks.constantStubWidth)}" />',
          'constant input',
        ),
      ];
      for (final (mark, text) in keys) {
        body.writeln('  $mark');
        _writeText(
          body,
          text,
          x: pad + 16,
          y: y + 8,
          anchor: 'start',
          baseline: 'middle',
          fontSize: labelFontSize,
          fill: palette.label,
          cssClass: 'legend-label',
        );
        y += row;
      }
      for (var i = 0; i < legend.length; i++) {
        final line = legend[i];
        final swatch = i < legendColors.length ? legendColors[i] : null;
        if (swatch != null) {
          body.writeln(
            '  <line class="legend-trace" x1="${_n(pad)}" y1="${_n(y + 8)}" '
            'x2="${_n(pad + 12)}" y2="${_n(y + 8)}" stroke="$swatch" '
            'stroke-width="3" stroke-linecap="round" />',
          );
        }
        final indent = swatch == null ? 0.0 : 16.0;
        _writeText(
          body,
          line,
          x: pad + indent,
          y: y + 8,
          anchor: 'start',
          baseline: 'middle',
          fontSize: labelFontSize,
          fill: palette.label,
          cssClass: 'legend-label',
        );
        wider(indent + estimateTextWidth(line, labelFontSize));
        y += row;
      }
      body.writeln('  </g>');
      y += pad / 2;
    }
    if (caption != null) {
      for (final line in caption.split('\n')) {
        _writeText(
          body,
          line,
          x: pad,
          y: y,
          anchor: 'start',
          baseline: 'hanging',
          fontSize: labelFontSize,
          fill: palette.label,
          cssClass: 'caption',
        );
        wider(estimateTextWidth(line, labelFontSize));
        y += row;
      }
      y += pad / 2;
    }
    final docWidth = width + 2 * pad;
    final docHeight = y;
    return (StringBuffer()
          ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
          ..writeln(
            '<svg xmlns="http://www.w3.org/2000/svg" '
            'width="${_n(docWidth)}" height="${_n(docHeight)}" '
            'viewBox="0 0 ${_n(docWidth)} ${_n(docHeight)}">',
          )
          ..writeln(
            '  <rect width="100%" height="100%" '
            'fill="${palette.background}" />',
          )
          ..write(body)
          ..writeln('</svg>'))
        .toString();
  }

  /// The three naming attributes of a group, escaped.
  static String _dataAttributes(String path, String driver, String model) =>
      'data-path="${_escape(path)}" data-driver="${_escape(driver)}" '
      'data-model="${_escape(model)}"';

  void _writeShape(
    StringBuffer buffer,
    SchematicCell cell,
    BoundingBox box,
    List<SymbolPrimitive> shape,
    SvgExportPalette palette,
    SvgExportNames names,
  ) {
    buffer.writeln(
      '  <g class="cell" data-kind="${cell.kind.name}" '
      '${_dataAttributes(names.path(cell.id), '', cell.type)} '
      'transform="translate(${_n(box.x)},${_n(box.y)})">',
    );
    for (final element in symbolShapeSvgElements(
      shape,
      body: palette.body,
      stroke: palette.stroke,
    )) {
      buffer.writeln('    $element');
    }
    buffer.writeln('  </g>');
  }

  void _writeCustomSymbol(
    StringBuffer buffer,
    SchematicCell cell,
    BoundingBox box,
    String document, {
    required String idPrefix,
    required SvgExportNames names,
  }) {
    final size = svgIntrinsicSize(document);
    final viewBox = size == null
        ? ''
        : ' viewBox="0 0 ${_n(size.width)} ${_n(size.height)}"';
    buffer
      ..writeln(
        '  <g class="cell" data-kind="${cell.kind.name}" '
        '${_dataAttributes(names.path(cell.id), '', cell.type)}>',
      )
      ..writeln(
        '  <svg class="custom-symbol" '
        'data-type="${_escape(cell.type)}" '
        'x="${_n(box.x)}" y="${_n(box.y)}" '
        'width="${_n(box.width)}" height="${_n(box.height)}"$viewBox '
        'preserveAspectRatio="xMidYMid meet" overflow="hidden">',
      )
      ..writeln(nestableSvgDocument(document, idPrefix: idPrefix))
      ..writeln('  </svg>')
      ..writeln('  </g>');
  }

  void _writePinNames(
    StringBuffer buffer,
    SchematicCell cell,
    NodePosition pos,
    Set<String> anchoredPins,
    SvgExportPalette palette,
  ) {
    const fontSize = labelFontSize * 0.8;
    const inset = SchematicDetailMarks.pinNameInset;
    final width = pos.bounds.width;
    final height = pos.bounds.height;
    for (final port in cell.ports) {
      if (!anchoredPins.contains(port.name)) continue;
      final box = pos.ports[port.id];
      if (box == null) continue;
      final cx = pos.bounds.x + box.x + box.width / 2;
      final cy = pos.bounds.y + box.y + box.height / 2;
      final left = pos.bounds.x;
      final top = pos.bounds.y;
      final face = symbolPinFace(box, width, height);
      final vertical =
          face == SchematicPortSide.west || face == SchematicPortSide.east;
      final (tx, ty, anchor, baseline) = switch (face) {
        SchematicPortSide.west => (left + inset, cy, 'start', 'middle'),
        SchematicPortSide.east => (left + width - inset, cy, 'end', 'middle'),
        SchematicPortSide.north => (cx, top + inset, 'middle', 'hanging'),
        SchematicPortSide.south => (
          cx,
          top + height - inset,
          'middle',
          'text-after-edge',
        ),
      };
      _writeText(
        buffer,
        port.name,
        x: tx,
        y: ty,
        anchor: anchor,
        baseline: baseline,
        fontSize: fontSize,
        fill: palette.label,
        cssClass: 'pin-name',
        maxWidth: math.max(1, (vertical ? width / 2 : width) - 2 * inset),
      );
    }
  }

  void _writePinMarks(
    StringBuffer buffer,
    SchematicCell cell,
    NodePosition pos,
    SvgExportPalette palette,
  ) {
    for (final port in cell.ports) {
      final box = pos.ports[port.id];
      if (box == null) continue;
      final cx = pos.bounds.x + box.x + box.width / 2;
      final cy = pos.bounds.y + box.y + box.height / 2;
      final tie = port.tie;
      final undriven = tie.kind == PinTieKind.undriven;
      if (tie.kind == PinTieKind.constant || undriven) {
        final outward = tieStubOutward(box, pos.bounds.width);
        final endX = cx + outward * SchematicDetailMarks.tieStubLength;
        final colour = undriven ? palette.undriven : palette.wire;
        final strokeWidth = undriven
            ? SchematicDetailMarks.undrivenStubWidth
            : SchematicDetailMarks.constantStubWidth;
        buffer.writeln(
          '  <line class="tie-stub" x1="${_n(cx)}" y1="${_n(cy)}" '
          'x2="${_n(endX)}" y2="${_n(cy)}" stroke="$colour" '
          'stroke-width="${_n(strokeWidth)}" />',
        );
        if (undriven) {
          const ring = SchematicDetailMarks.undrivenRingRadius;
          buffer.writeln(
            '  <circle class="undriven-ring" '
            'cx="${_n(endX + outward * ring)}" cy="${_n(cy)}" '
            'r="${_n(ring)}" fill="none" stroke="$colour" '
            'stroke-width="${_n(strokeWidth)}" />',
          );
        } else if (tie.constantText case final text?) {
          const gap = SchematicDetailMarks.tieLabelGap;
          _writeText(
            buffer,
            text,
            x: outward < 0 ? endX - gap : endX + gap,
            y: cy,
            anchor: outward < 0 ? 'end' : 'start',
            baseline: 'middle',
            fontSize: SchematicDetailMarks.tieLabelFontSize,
            fill: colour,
            cssClass: 'tie-label',
            maxWidth: 28,
          );
        }
      }
      buffer.writeln(
        '  <circle class="pin" cx="${_n(cx)}" cy="${_n(cy)}" '
        'r="${_n(SchematicDetailMarks.pinDotRadius)}" '
        'fill="${undriven ? palette.undriven : palette.pin}" />',
      );
    }
  }

  void _writeOutsideLabel(
    StringBuffer buffer,
    LaidOutGraph graph,
    SchematicCell cell,
    NodePosition pos,
    SvgExportPalette palette,
  ) {
    final label = cell.displayLabel;
    final maxWidth = math.max(
      pos.bounds.width,
      SchematicDetailMarks.outsideLabelMinWidth,
    );
    final width = math.min(
      estimateTextWidth(
        fitLabel(label, maxWidth, labelFontSize, elideStart: true),
        labelFontSize,
      ),
      maxWidth,
    );
    const height = labelFontSize * 1.4;
    final box = outsideLabelBox(
      pos.bounds,
      width,
      height,
      isFree: (candidate) => _isFreeOfOtherNodes(graph, candidate, cell.id),
    );
    buffer.writeln(
      '  <rect class="label-backing" x="${_n(box.x - 1)}" '
      'y="${_n(box.y - 1)}" width="${_n(box.width + 2)}" '
      'height="${_n(box.height + 2)}" fill="${palette.background}" '
      'fill-opacity="0.85" />',
    );
    _writeText(
      buffer,
      label,
      x: box.x + box.width / 2,
      y: box.y + box.height / 2,
      anchor: 'middle',
      baseline: 'middle',
      fontSize: labelFontSize,
      fill: palette.label,
      cssClass: 'cell-label',
      maxWidth: maxWidth,
      elideStart: true,
    );
  }

  static bool _isFreeOfOtherNodes(
    LaidOutGraph graph,
    BoundingBox rect,
    String selfId,
  ) {
    for (final node in graph.layout.nodes) {
      if (node.id == selfId) continue;
      final b = node.bounds;
      if (b.x < rect.right &&
          rect.x < b.right &&
          b.y < rect.bottom &&
          rect.y < b.bottom) {
        return false;
      }
    }
    return true;
  }

  static void _writeText(
    StringBuffer buffer,
    String text, {
    required double x,
    required double y,
    required String anchor,
    required String baseline,
    required double fontSize,
    required String fill,
    required String cssClass,
    double? maxWidth,
    bool elideStart = false,
  }) {
    final shown = maxWidth == null
        ? text
        : fitLabel(text, maxWidth, fontSize, elideStart: elideStart);
    // A shortened label keeps its full text as the element's tooltip.
    final title = shown == text ? '' : '<title>${_escape(text)}</title>';
    buffer.writeln(
      '  <text class="$cssClass" x="${_n(x)}" y="${_n(y)}" '
      'font-family="sans-serif" font-size="${_n(fontSize)}" fill="$fill" '
      'text-anchor="$anchor" dominant-baseline="$baseline">'
      '${_escape(shown)}$title</text>',
    );
  }
}

/// The SVG elements that draw [shape] in a cell's local box, one per piece,
/// filled with [body] and outlined with [stroke] as the canvas painters fill
/// and outline them.
List<String> symbolShapeSvgElements(
  List<SymbolPrimitive> shape, {
  required String body,
  required String stroke,
}) {
  return <String>[
    for (final piece in shape)
      _svgElement(
        piece,
        'fill="${piece.style == SymbolPrimitiveStyle.filledOutline ? body : 'none'}" '
        'stroke="$stroke" stroke-width="${_n(symbolStrokeWidth)}"',
      ),
  ];
}

String _svgElement(SymbolPrimitive piece, String paint) => switch (piece) {
  SymbolPath(:final commands) => '<path d="${svgPathData(commands)}" $paint />',
  SymbolCircle(:final cx, :final cy, :final radius) =>
    '<circle cx="${_n(cx)}" cy="${_n(cy)}" r="${_n(radius)}" $paint />',
  SymbolRect(
    :final left,
    :final top,
    :final right,
    :final bottom,
    :final cornerRadius,
  ) =>
    '<rect x="${_n(left)}" y="${_n(top)}" '
        'width="${_n(right - left)}" height="${_n(bottom - top)}"'
        '${cornerRadius > 0 ? ' rx="${_n(cornerRadius)}"' : ''} $paint />',
};

/// [commands] as SVG path data. An arc is clockwise (sweep flag 1) and the
/// smaller of the two (large-arc flag 0), as `Path.arcToPoint` draws it by
/// default.
String svgPathData(List<SymbolPathCommand> commands) => commands
    .map(
      (command) => switch (command) {
        SymbolMoveTo(:final x, :final y) => 'M ${_n(x)} ${_n(y)}',
        SymbolLineTo(:final x, :final y) => 'L ${_n(x)} ${_n(y)}',
        SymbolArcTo(:final x, :final y, :final radius) =>
          'A ${_n(radius)} ${_n(radius)} 0 0 1 ${_n(x)} ${_n(y)}',
        SymbolQuadTo(:final cx, :final cy, :final x, :final y) =>
          'Q ${_n(cx)} ${_n(cy)} ${_n(x)} ${_n(y)}',
        SymbolClose() => 'Z',
      },
    )
    .join(' ');

/// A width for [text] at [fontSize], for placing a label whose rendered
/// width the export cannot measure: the average advance of a sans-serif
/// face, about 0.6 of the font size a character.
double estimateTextWidth(String text, double fontSize) =>
    text.length * fontSize * 0.6;

/// [text] shortened to about [maxWidth] at [fontSize] ([estimateTextWidth]),
/// as the canvas shortens its labels: an ellipsis replaces the start when
/// [elideStart] (a flat netlist's cell names share a long dotted prefix, and
/// the end tells them apart), otherwise the end. Unchanged when it fits.
String fitLabel(
  String text,
  double maxWidth,
  double fontSize, {
  bool elideStart = false,
}) {
  if (estimateTextWidth(text, fontSize) <= maxWidth) return text;
  final keep = math.max(0, (maxWidth / (fontSize * 0.6)).floor() - 1);
  return elideStart
      ? '\u2026${text.substring(text.length - keep)}'
      : '${text.substring(0, keep)}\u2026';
}

/// [document], a standalone SVG document, rewritten to nest inside the
/// export's per-cell `<svg>` wrapper, whose `viewBox` is the document's
/// intrinsic size ([svgIntrinsicSize]).
///
/// * The XML prolog and doctype go; the export has its own.
/// * The root element's `width` and `height` become `100%`, so it fills the
///   wrapper's viewBox and the renderer scales its own viewBox into that,
///   as the canvas does. Left as written, a size in other units than the
///   viewBox (`width="40mm"` over `viewBox="0 0 40 20"`, or `width="200"`)
///   makes a viewport larger than the wrapper's viewBox, and the wrapper
///   clips the drawing to its top-left part.
/// * Every `id` gets [idPrefix], as do the `url(#…)`, `href="#…"` and
///   `<style>` selector references to it, so two symbols in one export
///   cannot resolve each other's gradients, clip paths or markers.
@visibleForTesting
String nestableSvgDocument(String document, {required String idPrefix}) {
  var out = _stripProlog(document);

  final root = RegExp(r'<svg\b([^>]*)>', caseSensitive: false).firstMatch(out);
  if (root != null) {
    var attributes = root.group(1)!;
    final selfClosing = attributes.trimRight().endsWith('/');
    if (selfClosing) {
      attributes = attributes.substring(0, attributes.lastIndexOf('/'));
    }
    attributes = attributes.replaceAll(
      RegExp(
        r'''\s(?:width|height)\s*=\s*(?:"[^"]*"|'[^']*')''',
        caseSensitive: false,
      ),
      '',
    );
    final tag =
        '<svg${attributes.trimRight()} width="100%" height="100%"'
        '${selfClosing ? '/' : ''}>';
    out = out.replaceRange(root.start, root.end, tag);
  }

  final ids = <String>{
    for (final match in RegExp(
      r'''\sid\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    ).allMatches(out))
      match.group(1) ?? match.group(2)!,
  }..remove('');
  if (ids.isEmpty) return out;
  String renamed(String id) => ids.contains(id) ? '$idPrefix$id' : id;

  return out
      .replaceAllMapped(
        RegExp(r'''(\sid\s*=\s*)(["'])([^"']*)\2'''),
        (m) => '${m[1]}${m[2]}${renamed(m[3]!)}${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'''(url\(\s*["']?#)([^)"'\s]+)'''),
        (m) => '${m[1]}${renamed(m[2]!)}',
      )
      .replaceAllMapped(
        RegExp(r'''((?:xlink:)?href\s*=\s*["']#)([^"']+)'''),
        (m) => '${m[1]}${renamed(m[2]!)}',
      )
      .replaceAllMapped(
        RegExp(r'(<style\b[^>]*>)([\s\S]*?)(</style>)', caseSensitive: false),
        (m) {
          final css = m[2]!.replaceAllMapped(
            RegExp(r'#([A-Za-z_][\w-]*)'),
            (s) => '#${renamed(s[1]!)}',
          );
          return '${m[1]}$css${m[3]}';
        },
      );
}

/// The `data-driver` values of one drawing, from one pass over its wires.
///
/// A group names every distinct pin that drives one of its bits, in bit
/// order (least significant first, the order of the net's bits in the
/// design), space-separated: `wire [1:0] q` with `q[0]` from `a.Q` and
/// `q[1]` from `b.Q` is `top.a.Q top.b.Q`.
class _Drivers {
  _Drivers(SchematicGraph graph, this._names) {
    for (final edge in graph.edges) {
      _sourceOfBit.putIfAbsent(edge.netId, () => edge.sourcePortId);
      if (edge.sourcePortId.startsWith('port:')) {
        _portsDriving.add(edge.sourcePortId);
      }
      if (edge.targetPortId.startsWith('port:')) {
        (_bitsIntoPort[edge.targetPortId] ??= <int>{}).add(edge.netId);
      }
    }
    var i = 0;
    for (final bit in _names.nets.keys) {
      _bitOrder[bit] = i++;
    }
  }

  final SvgExportNames _names;

  /// The driving pin of each bit a wire carries (the source of its first
  /// wire).
  final Map<int, String> _sourceOfBit = <int, String>{};

  /// The module ports that drive a wire (inputs).
  final Set<String> _portsDriving = <String>{};

  /// The bits of the wires that end on each module port (outputs).
  final Map<String, Set<int>> _bitsIntoPort = <String, Set<int>>{};

  /// Each bit's place in [SvgExportNames.nets], whose keys run through each
  /// net's bits in order.
  final Map<int, int> _bitOrder = <int, int>{};

  /// Every pin driving one of [bits], in bit order; empty for none.
  String ofBits(Iterable<int> bits) {
    final ordered = bits.toList()
      ..sort((a, b) {
        final byOrder = (_bitOrder[a] ?? 1 << 30).compareTo(
          _bitOrder[b] ?? 1 << 30,
        );
        return byOrder != 0 ? byOrder : a.compareTo(b);
      });
    final pins = <String>{
      for (final bit in ordered)
        if (_sourceOfBit[bit] case final source?) _names.pinPath(source),
    };
    return pins.join(' ');
  }

  /// The pins driving module port [portId]: the port itself when it drives
  /// a wire (an input), else every pin driving a wire that ends on it (an
  /// output), in bit order; empty when no wire touches it.
  String ofPort(String portId) {
    if (_portsDriving.contains(portId)) return _names.pinPath(portId);
    return ofBits(_bitsIntoPort[portId] ?? const <int>{});
  }
}

String _stripProlog(String document) => document
    .replaceFirst(RegExp(r'^\s*<\?xml[^>]*\?>\s*'), '')
    .replaceFirst(RegExp(r'^\s*<!DOCTYPE[^>]*>\s*', caseSensitive: false), '');

String _n(double value) => value.toStringAsFixed(2);

@visibleForTesting
String svgEscape(String value) => _escape(value);

String _escape(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
