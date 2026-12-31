// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// prefer_initializing_formals: the SchematicCanvasRenderObject
// constructor takes public named params (`laidOut`, `transform`, …) but
// stores them into private fields (`_laidOut`, `_transform`, …) so the
// markNeedsPaint setters work. Dart does not allow `this._foo` from a
// non-private named parameter, so the explicit assignment is the only
// way to bridge the public/private boundary.
// ignore_for_file: prefer_initializing_formals

import 'dart:math' as math;

import 'package:crux_collections/crux_collections.dart';
import 'package:crux_material/crux_material.dart';
import 'package:netcrux/core/theme/netcrux_colors.dart';
import 'package:netcrux/domain/models/activity/activity_color_scheme.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/boundary_port_label.dart';
import 'package:netcrux/domain/models/schematic/cell_kind.dart';
import 'package:netcrux/domain/models/schematic/cone_frame_metrics.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/pin_tie.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_value_label.dart';
import 'package:netcrux/domain/models/schematic/symbol_shapes.dart'
    as shapes
    show symbolPinFace;
import 'package:netcrux/domain/models/schematic/symbol_shapes.dart'
    hide symbolPinFace;
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/selection/selection.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/collaboration/collab_presence_overlay_provider.dart';
import 'package:netcrux/features/viewer/providers/pane_render_stats.dart';
import 'package:netcrux/features/viewer/rendering/annotation_badge_layout.dart';
import 'package:netcrux/features/viewer/rendering/fanout_summary_labels.dart';
import 'package:netcrux/features/viewer/rendering/lod_band.dart';
import 'package:netcrux/features/viewer/rendering/overview_batch.dart';
import 'package:netcrux/features/viewer/rendering/trace_paint.dart';
import 'package:netcrux/features/viewer/services/schematic_scene_index.dart';
import 'package:netcrux/features/viewer/symbols/cell_body_painter_factory.dart';
import 'package:netcrux/features/viewer/symbols/symbol_painters.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';
import 'package:netcrux/services/schematic/schematic_annotation_markers_provider.dart';
import 'package:netcrux/services/schematic/schematic_crossing_overlay_provider.dart';
import 'package:netcrux/shared/widgets/start_ellipsis_text.dart';

/// Sink the [SchematicCanvasRenderObject] writes its paint-time
/// metrics into. The viewer wires this to [PaneRenderStatsNotifier];
/// tests can supply a recording stub.
abstract interface class RenderStatsSink {
  /// Records [stats] for the most-recently-completed paint.
  void record(PaneRenderStats stats);
}

/// Viewport transform applied to the schematic before painting:
/// uniform scale (`zoom`) then translate (`offset`). Mirrors the
/// mental model the gesture handler maintains.
@immutable
class ViewportTransform {
  /// Creates a viewport transform.
  const ViewportTransform({
    required this.zoom,
    required this.offset,
  });

  /// Identity transform — 1.0 zoom, zero offset.
  static const ViewportTransform identity = ViewportTransform(
    zoom: 1,
    offset: Offset.zero,
  );

  /// Uniform scale factor.
  final double zoom;

  /// Translation in canvas pixels applied after scaling.
  final Offset offset;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ViewportTransform &&
          other.zoom == zoom &&
          other.offset == offset);

  @override
  int get hashCode => Object.hash(zoom, offset);

  @override
  String toString() => 'ViewportTransform(zoom=$zoom, offset=$offset)';
}

/// Widget host for [SchematicCanvasRenderObject].
class SchematicCanvas extends LeafRenderObjectWidget {
  /// Creates the canvas widget.
  const SchematicCanvas({
    required this.laidOut,
    required this.transform,
    required this.statsSink,
    this.selection = Selection.empty,
    this.overlay = TraceOverlay.empty,
    this.cellBodyPainterFactory = defaultCellBodyPainterFactory,
    this.netActivityColorOverride,
    this.cellColorOverride,
    this.crossingOverlay,
    this.annotationMarkers,
    this.overlayMarks,
    this.presenceOverlay,
    this.valueLabels,
    this.filterViewMode = false,
    this.theme,
    this.cullingEnabled = true,
    super.key,
  });

  /// The graph to paint.
  final LaidOutGraph laidOut;

  /// Current viewport transform.
  final ViewportTransform transform;

  /// Sink for per-frame metrics.
  final RenderStatsSink statsSink;

  /// Current multi-selection (every element gets the selection accent; the
  /// primary element is rendered with the brighter primary accent).
  final Selection selection;

  /// Currently active trace overlay (dims non-highlighted elements).
  final TraceOverlay overlay;

  /// Factory consulted to pick the body painter for each cell.
  /// Defaults to [defaultCellBodyPainterFactory] so open-core
  /// rendering is unchanged. The Pro overlay threads through a
  /// factory that consults the [CustomCellSymbolRegistry] snapshot.
  final CellBodyPainterFactory cellBodyPainterFactory;

  /// Optional per-edge color override map keyed by [SchematicEdge.id]
  /// — when an edge id is present the painter renders the wire at
  /// the supplied color in place of the default base paint
  /// (selection + dim overlays still win). The Pro overlay's
  /// Switching Activity Heatmap publishes this map; open-core
  /// passes `null` so wires render at the theme's default
  /// `onSurfaceVariant`. While a map is present, a wire missing from it
  /// paints at [ActivityColorScheme.uncoloredWireOpacity]. See the
  /// `netActivityColorOverrideProvider` entry in `docs/ARCHITECTURE.md`
  /// §10.
  final Map<String, Color>? netActivityColorOverride;

  /// Optional per-cell color map keyed by [SchematicCell.id]: each cell it
  /// names is drawn with a translucent fill and an outline in the supplied
  /// color, over the cell body and the wires. `null` (the open-core
  /// default) skips the pass. See `cellColorOverrideProvider`.
  final Map<String, Color>? cellColorOverride;

  /// Optional severity-coded crossing overlay published by the Pro
  /// overlay's CDC + Reset-domain features. When non-null, the
  /// painter draws a severity-colored outline around every cell
  /// named in the overlay's source / destination / intermediate
  /// sets. Open-core passes `null` so the painter skips this pass.
  /// See `schematicCrossingOverlayProvider`.
  final SchematicCrossingOverlay? crossingOverlay;

  /// The annotated elements of the scope on the canvas, each drawn with a
  /// note badge on its corner in the mid and detail bands. `null` (the
  /// open-core default) or empty skips the badge pass, so a canvas with no
  /// annotations paints exactly as it would without the seam. See
  /// `schematicAnnotationMarkersProvider`.
  final SchematicAnnotationMarkers? annotationMarkers;

  /// The overlay files' marks on the scope on the canvas: outlines, tints,
  /// wire colours, labels and severity badges, drawn after the design and
  /// before the crossing overlay. `null` or empty skips the pass. See
  /// `netOverlayScopeMarksProvider`.
  final NetOverlayScopeMarks? overlayMarks;

  /// Remote participants' cursors and selections in a collaborative
  /// session, already filtered to the scope on screen. `null` outside a
  /// session — including for the whole life of an open-core build, whose
  /// no-op collaboration service never opens one. See
  /// `collabPresenceOverlayProvider`.
  final CollabPresenceOverlay? presenceOverlay;

  /// What each wire carries at the WaveCrux cursor, one label per net, drawn
  /// beside the wire over everything but the collaboration presence, on the
  /// backing the outside cell labels use. `null` or empty (the toggle off,
  /// no cursor, a build without a peer) skips the pass. See
  /// `waveformValuesProvider`.
  final List<SchematicValueLabel>? valueLabels;

  /// When `true` *and* a [overlay] is active, the painter skips
  /// non-highlighted cells / edges / boundary ports entirely rather
  /// than dimming them. Lets the Cone-of-Influence UI surface a
  /// "show only the COI sub-graph" toggle without redesigning the
  /// dispatch path. Open-core resolves the
  /// [coiFilterViewModeProvider] to `false` so the canvas paints
  /// normally without the Pro overlay present.
  final bool filterViewMode;

  /// Optional theme override — defaults to `Theme.of(context)` when
  /// `null`. Exposed so tests can pump a fixed theme without
  /// constructing a full MaterialApp.
  final ThemeData? theme;

  /// Whether the painter culls off-screen elements. Always `true` in
  /// production; the paint benchmark sets it `false` to measure the
  /// no-cull baseline.
  final bool cullingEnabled;

  /// The labels of the summary boxes, in the locale of [context] when it
  /// has NetCrux's localizations, the English fallback otherwise.
  static String Function(FanoutSummary) _fanoutLabeler(BuildContext context) {
    final l10n = Localizations.of<L10N>(context, L10N);
    return (summary) => fanoutSummaryLabel(summary, l10n);
  }

  @override
  SchematicCanvasRenderObject createRenderObject(BuildContext context) {
    return SchematicCanvasRenderObject(
      fanoutLabel: _fanoutLabeler(context),
      laidOut: laidOut,
      transform: transform,
      statsSink: statsSink,
      selection: selection,
      overlay: overlay,
      cellBodyPainterFactory: cellBodyPainterFactory,
      netActivityColorOverride: netActivityColorOverride,
      cellColorOverride: cellColorOverride,
      crossingOverlay: crossingOverlay,
      annotationMarkers: annotationMarkers,
      overlayMarks: overlayMarks,
      presenceOverlay: presenceOverlay,
      valueLabels: valueLabels,
      filterViewMode: filterViewMode,
      theme: theme ?? Theme.of(context),
      cullingEnabled: cullingEnabled,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    SchematicCanvasRenderObject renderObject,
  ) {
    renderObject
      ..fanoutLabel = _fanoutLabeler(context)
      ..laidOut = laidOut
      ..transform = transform
      ..statsSink = statsSink
      ..selection = selection
      ..overlay = overlay
      ..cellBodyPainterFactory = cellBodyPainterFactory
      ..netActivityColorOverride = netActivityColorOverride
      ..cellColorOverride = cellColorOverride
      ..crossingOverlay = crossingOverlay
      ..annotationMarkers = annotationMarkers
      ..overlayMarks = overlayMarks
      ..presenceOverlay = presenceOverlay
      ..valueLabels = valueLabels
      ..filterViewMode = filterViewMode
      ..theme = theme ?? Theme.of(context)
      ..cullingEnabled = cullingEnabled;
  }
}

/// Direct-paint render object for the schematic canvas.
class SchematicCanvasRenderObject extends RenderBox {
  /// Creates a schematic canvas render object.
  SchematicCanvasRenderObject({
    required LaidOutGraph laidOut,
    required ViewportTransform transform,
    required RenderStatsSink statsSink,
    required ThemeData theme,
    Selection selection = Selection.empty,
    TraceOverlay overlay = TraceOverlay.empty,
    CellBodyPainterFactory cellBodyPainterFactory =
        defaultCellBodyPainterFactory,
    Map<String, Color>? netActivityColorOverride,
    Map<String, Color>? cellColorOverride,
    SchematicCrossingOverlay? crossingOverlay,
    SchematicAnnotationMarkers? annotationMarkers,
    NetOverlayScopeMarks? overlayMarks,
    CollabPresenceOverlay? presenceOverlay,
    List<SchematicValueLabel>? valueLabels,
    bool filterViewMode = false,
    bool cullingEnabled = true,
    String Function(FanoutSummary) fanoutLabel = fanoutSummaryFallbackLabel,
  }) : _fanoutLabel = fanoutLabel,
       _laidOut = laidOut,
       _transform = transform,
       _statsSink = statsSink,
       _theme = theme,
       _selection = selection,
       _overlay = overlay,
       _cellBodyPainterFactory = cellBodyPainterFactory,
       _netActivityColorOverride = netActivityColorOverride,
       _cellColorOverride = cellColorOverride,
       _crossingOverlay = crossingOverlay,
       _annotationMarkers = annotationMarkers,
       _overlayMarks = overlayMarks,
       _presenceOverlay = presenceOverlay,
       _valueLabels = valueLabels,
       _filterViewMode = filterViewMode,
       _cullingEnabled = cullingEnabled;

  String Function(FanoutSummary) _fanoutLabel;

  /// The label of each summary box (`DFF ×812`), in the canvas's locale.
  String Function(FanoutSummary) get fanoutLabel => _fanoutLabel;
  set fanoutLabel(String Function(FanoutSummary) value) {
    if (identical(value, _fanoutLabel)) return;
    _fanoutLabel = value;
    if (_laidOut.layout.fanoutSummaries.isNotEmpty) markNeedsPaint();
  }

  LaidOutGraph _laidOut;

  /// Currently displayed graph.
  LaidOutGraph get laidOut => _laidOut;
  set laidOut(LaidOutGraph value) {
    if (value == _laidOut) return;
    _laidOut = value;
    // Cell geometry (label max-width) and displayLabels are tied to the
    // layout, so the memoized text layouts are stale once it changes.
    _clearTextLayoutCache();
    markNeedsPaint();
  }

  ViewportTransform _transform;

  /// Current viewport transform.
  ViewportTransform get transform => _transform;
  set transform(ViewportTransform value) {
    if (value == _transform) return;
    _transform = value;
    markNeedsPaint();
  }

  RenderStatsSink _statsSink;

  /// Sink that receives per-frame metrics.
  RenderStatsSink get statsSink => _statsSink;
  set statsSink(RenderStatsSink value) {
    if (identical(value, _statsSink)) return;
    _statsSink = value;
  }

  ThemeData _theme;

  /// Active theme — controls symbol fill / stroke / accent.
  ThemeData get theme => _theme;
  set theme(ThemeData value) {
    if (value == _theme) return;
    _theme = value;
    // Label styles are derived from the theme, so cached layouts (which
    // bake in colour + font metrics) must be rebuilt.
    _clearTextLayoutCache();
    markNeedsPaint();
  }

  bool _cullingEnabled;

  /// Whether the painter culls cells / edges / boundary ports that fall
  /// entirely outside the visible design-space rect. Always `true` in
  /// production; the paint benchmark flips it to `false` to measure
  /// the no-cull baseline against the culled path.
  bool get cullingEnabled => _cullingEnabled;
  set cullingEnabled(bool value) {
    if (value == _cullingEnabled) return;
    _cullingEnabled = value;
    markNeedsPaint();
  }

  /// Per-layout-instance cache of laid-out label [TextPainter]s, keyed by
  /// `<kind>:<id>:<band>`. At the detail LOD band the painter drew and
  /// laid out a fresh `TextPainter` per cell (and per boundary port)
  /// *every frame*, including for off-screen cells; memoizing the layout
  /// turns that into a one-time cost per label. Invalidated whenever the
  /// [laidOut] graph or [theme] changes (see the respective setters) and
  /// disposed in [dispose].
  ///
  /// Bounded by [_maxTextLayoutCacheEntries] and evicted least-recently-used.
  /// Without a cap a single large scope caches one laid-out `TextPainter`
  /// per label for the whole layout — every cell and boundary port,
  /// on-screen or not — and each painter retains a laid-out paragraph.
  /// Viewport culling means only a window of those labels is ever drawn
  /// again, so the cap keeps the retained set proportional to what the
  /// user can actually see rather than to design size.
  ///
  /// The cache disposes what it evicts, and [LruCache.clear] runs the same
  /// callback for every entry, so invalidation is one call.
  final LruCache<String, TextPainter> _textLayoutCache =
      LruCache<String, TextPainter>(
        maxEntries: _maxTextLayoutCacheEntries,
        onEvict: (_, painter) => painter.dispose(),
      );

  /// Maximum laid-out label painters retained at once. Comfortably above
  /// the number of labels a detail-band viewport can show, so a normal
  /// pan/zoom session never evicts a label it is about to redraw.
  static const int _maxTextLayoutCacheEntries = 2048;

  /// Returns the cached laid-out painter for [key], building and caching
  /// it on first use and promoting it to the LRU tail. The caller owns
  /// nothing — the cache disposes the painter on eviction or invalidation.
  ///
  /// A label too wide for [maxWidth] loses its end behind an ellipsis, or
  /// its start when [elideStart] is set ([startElidedText]).
  TextPainter _labelLayout(
    String key,
    String text,
    TextStyle style,
    double maxWidth, {
    bool elideStart = false,
  }) {
    // A read promotes the entry, so a label drawn every frame stays resident.
    final cached = _textLayoutCache[key];
    if (cached != null) return cached;
    final shown = elideStart
        ? startElidedText(text, style: style, maxWidth: maxWidth)
        : text;
    final painter = TextPainter(
      text: TextSpan(text: shown, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    _textLayoutCache[key] = painter;
    return painter;
  }

  void _clearTextLayoutCache() => _textLayoutCache.clear();

  @override
  void dispose() {
    _clearTextLayoutCache();
    super.dispose();
  }

  Selection _selection;

  /// Current selection (drives accent overlays).
  Selection get selection => _selection;
  set selection(Selection value) {
    if (value == _selection) return;
    _selection = value;
    markNeedsPaint();
  }

  /// Cell ids in the current selection. Computed on demand from
  /// [_selection.elements] — avoids materializing a per-paint set
  /// when no cells are selected.
  Set<String> _selectedCellIds() {
    if (_selection.isEmpty) return const <String>{};
    final ids = <String>{};
    for (final element in _selection.elements) {
      switch (element) {
        case SelectedElementCell(:final cellId):
          ids.add(cellId);
        case SelectedElementPort(:final cellId):
          // Selecting a port should also highlight its cell so the
          // user sees what they clicked into. Cheap and matches
          // WaveCrux's "signal owns the lane" idiom.
          ids.add(cellId);
        case SelectedElementNone():
        case SelectedElementBoundaryPort():
        case SelectedElementWire():
          break;
      }
    }
    return ids;
  }

  /// Port ids (`cellName:portName`) in the current selection.
  Set<String> _selectedPortIds() {
    if (_selection.isEmpty) return const <String>{};
    final ids = <String>{};
    for (final element in _selection.elements) {
      if (element is SelectedElementPort) ids.add(element.portId);
    }
    return ids;
  }

  /// Edge ids in the current selection (wire selections).
  Set<String> _selectedEdgeIds() {
    if (_selection.isEmpty) return const <String>{};
    final ids = <String>{};
    for (final element in _selection.elements) {
      if (element is SelectedElementWire) ids.add(element.edgeId);
    }
    return ids;
  }

  /// Net ids in the current selection (wire selections).
  ///
  /// Wire selections are keyed by net, not by a single laid-out edge: a
  /// selected wire lights every routed segment of its net, matched on
  /// [EdgeRoute.netId]. The laid-out and schematic-graph edge ids are the
  /// same (both come from `enumerateNetEdges`), so the edge id also
  /// matches; the net match is what lights the rest of the net, and what
  /// keeps a wire restored from a saved session, whose edge id may no
  /// longer exist, lit. Negative sentinel net ids (an unresolved hit) are
  /// dropped so they can never match a real edge, except on a wire of
  /// another module in a cone view that crossed module boundaries (one with
  /// an origin): its negative id is the one the drawing gave that module's
  /// net, and matches the drawn edges of that net ([_drawnNetIdOf]).
  Set<int> _selectedWireNetIds() {
    if (_selection.isEmpty) return const <int>{};
    final ids = <int>{};
    for (final element in _selection.elements) {
      if (element is SelectedElementWire &&
          (element.netId >= 0 || element.origin != null)) {
        ids.add(element.netId);
      }
    }
    return ids;
  }

  /// The net id [edge] is drawn with: [EdgeRoute.netId], read from the id,
  /// or, for a wire of another module in a crossing cone view (`@<path>/...`,
  /// which carries no net in its id), the negative id the drawing gave it.
  int? _drawnNetIdOf(EdgeRoute edge) =>
      edge.netId ??
      (edge.id.startsWith('@')
          ? _laidOut.graph.findEdge(edge.id)?.netId
          : null);

  /// Boundary-port ids in the current selection.
  Set<String> _selectedBoundaryPortIds() {
    if (_selection.isEmpty) return const <String>{};
    final ids = <String>{};
    for (final element in _selection.elements) {
      if (element is SelectedElementBoundaryPort) ids.add(element.portId);
    }
    return ids;
  }

  TraceOverlay _overlay;

  /// Current trace overlay (drives the dim/highlight split).
  TraceOverlay get overlay => _overlay;
  set overlay(TraceOverlay value) {
    if (value == _overlay) return;
    _overlay = value;
    markNeedsPaint();
  }

  CellBodyPainterFactory _cellBodyPainterFactory;

  /// Factory consulted to pick the body painter for each cell. The
  /// Pro overlay registers a factory backed by the
  /// [CustomCellSymbolRegistry] snapshot; open-core uses
  /// [defaultCellBodyPainterFactory].
  CellBodyPainterFactory get cellBodyPainterFactory => _cellBodyPainterFactory;
  set cellBodyPainterFactory(CellBodyPainterFactory value) {
    if (identical(value, _cellBodyPainterFactory)) return;
    _cellBodyPainterFactory = value;
    markNeedsPaint();
  }

  Map<String, Color>? _netActivityColorOverride;

  /// Per-edge color override map (keyed by [SchematicEdge.id])
  /// published by the Pro overlay's Switching Activity Heatmap. The
  /// painter applies these colors to edges in [_paintEdges] *after*
  /// the dim-overlay branch but *before* the selection branch, so
  /// activity colors are visible on highlighted edges while
  /// selection accent still wins. A wire the map has no color for
  /// paints dimmed while the map is present. `null` (open-core default)
  /// skips the per-edge color lookup entirely.
  Map<String, Color>? get netActivityColorOverride => _netActivityColorOverride;
  set netActivityColorOverride(Map<String, Color>? value) {
    if (identical(value, _netActivityColorOverride)) return;
    _netActivityColorOverride = value;
    markNeedsPaint();
  }

  Map<String, Color>? _cellColorOverride;

  /// Per-cell color map (keyed by [SchematicCell.id]) an overlay publishes
  /// through `cellColorOverrideProvider`. Drawn as a pass after the cells,
  /// wires and boundary ports and before the crossing overlay, so a
  /// crossing's outline stays on top of it. The cost is O(map entries) per
  /// frame: each id is resolved through [NetlistLayout.findNode]'s index.
  /// `null` (open-core default) skips the pass entirely.
  Map<String, Color>? get cellColorOverride => _cellColorOverride;
  set cellColorOverride(Map<String, Color>? value) {
    if (identical(value, _cellColorOverride)) return;
    _cellColorOverride = value;
    markNeedsPaint();
  }

  SchematicCrossingOverlay? _crossingOverlay;

  /// Severity-coded crossing overlay published by the Pro overlay's
  /// CDC + Reset-domain analysis features. Drawn as an extra pass
  /// after cells / edges / boundary ports — outlines every cell
  /// named in the overlay's source / destination / intermediate
  /// sets with the overlay's [SchematicCrossingOverlay.severityColor].
  /// `null` (open-core default) skips the extra pass entirely. See
  /// `schematicCrossingOverlayProvider`.
  SchematicCrossingOverlay? get crossingOverlay => _crossingOverlay;
  set crossingOverlay(SchematicCrossingOverlay? value) {
    if (value == _crossingOverlay) return;
    _crossingOverlay = value;
    markNeedsPaint();
  }

  SchematicAnnotationMarkers? _annotationMarkers;

  /// The annotated elements of the scope on the canvas, each badged on its
  /// corner after the crossing overlay. `null` or empty skips the pass. See
  /// `schematicAnnotationMarkersProvider`.
  SchematicAnnotationMarkers? get annotationMarkers => _annotationMarkers;
  set annotationMarkers(SchematicAnnotationMarkers? value) {
    if (value == _annotationMarkers) return;
    _annotationMarkers = value;
    markNeedsPaint();
  }

  NetOverlayScopeMarks? _overlayMarks;

  /// The overlay files' marks on the scope on the canvas, drawn after the
  /// design and before the crossing overlay. `null` or empty skips the
  /// pass. See `netOverlayScopeMarksProvider`.
  NetOverlayScopeMarks? get overlayMarks => _overlayMarks;
  set overlayMarks(NetOverlayScopeMarks? value) {
    if (identical(value, _overlayMarks)) return;
    _overlayMarks = value;
    markNeedsPaint();
  }

  CollabPresenceOverlay? _presenceOverlay;

  /// Remote participants' cursors and selections, drawn as the last pass
  /// so a colleague's marker is never hidden under the design. `null`
  /// (the open-core default, and the state whenever no session is
  /// running) skips the pass entirely. See
  /// `collabPresenceOverlayProvider`.
  CollabPresenceOverlay? get presenceOverlay => _presenceOverlay;
  set presenceOverlay(CollabPresenceOverlay? value) {
    if (value == _presenceOverlay) return;
    _presenceOverlay = value;
    markNeedsPaint();
  }

  List<SchematicValueLabel>? _valueLabels;

  /// The values at the WaveCrux cursor, drawn after the annotation badges
  /// and before the presence overlay. `null` or empty skips the pass.
  List<SchematicValueLabel>? get valueLabels => _valueLabels;
  set valueLabels(List<SchematicValueLabel>? value) {
    if (identical(value, _valueLabels)) return;
    _valueLabels = value;
    markNeedsPaint();
  }

  bool _filterViewMode;

  /// When `true` *and* an [_overlay] is active, the painter skips
  /// non-highlighted cells / edges / boundary ports entirely (rather
  /// than dimming them). Default `false` preserves the dim-only
  /// behavior open-core ships by default.
  bool get filterViewMode => _filterViewMode;
  set filterViewMode(bool value) {
    if (value == _filterViewMode) return;
    _filterViewMode = value;
    markNeedsPaint();
  }

  int _frameNumber = 0;

  /// Frame counter — increments on every paint. Exposed so widget /
  /// integration tests can assert "the canvas painted".
  int get framesPainted => _frameNumber;

  /// Active LOD band for the most recently completed paint. Exposed so
  /// LOD-band golden tests can confirm the painter took the band they
  /// expected without poking the canvas output.
  LodBand get lastLodBand => _lastLodBand;
  LodBand _lastLodBand = LodBand.detail;

  @override
  bool get sizedByParent => true;

  @override
  void performResize() {
    size = constraints.biggest;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final stopwatch = Stopwatch()..start();
    final canvas = context.canvas
      ..save()
      ..clipRect(offset & size)
      ..translate(offset.dx, offset.dy);
    // Background — explicit fill so the canvas is solid even when
    // there's no design loaded yet.
    final background = Paint()..color = _theme.colorScheme.surface;
    canvas
      ..drawRect(Offset.zero & size, background)
      ..translate(_transform.offset.dx, _transform.offset.dy)
      ..scale(_transform.zoom, _transform.zoom);

    _lastLodBand = LodBandRouter.bandFor(_transform.zoom);

    final visibleRect = _visibleDesignRect();

    var paintedCells = 0;
    var paintedEdges = 0;
    if (!_laidOut.isEmpty) {
      // A cone view's module frames sit under everything they hold.
      _paintConeFrames(canvas, _lastLodBand, visibleRect);
      paintedCells = _paintCells(canvas, _lastLodBand, visibleRect);
      paintedEdges = _paintEdges(canvas, _lastLodBand, visibleRect);
      _paintFanoutSummaries(canvas, _lastLodBand, visibleRect);
      _paintBoundaryPorts(canvas, _lastLodBand, visibleRect);
      // Labels of cells drawn with a custom symbol sit outside the drawing,
      // where wires may pass, so they paint over the wires on a backing.
      _paintOutsideCellLabels(canvas);
      final cellColors = _cellColorOverride;
      if (cellColors != null && cellColors.isNotEmpty) {
        _paintCellColors(canvas, cellColors, visibleRect);
      }
      // The overlay files' marks: over the design, under the crossing
      // overlay, the annotation badges and presence.
      final marks = _overlayMarks;
      if (marks != null && !marks.isEmpty) {
        _paintOverlayMarks(canvas, marks, _lastLodBand, visibleRect);
      }
      // Crossing overlay paints last, on top of everything the passes
      // above drew — including the per-cell selection accent, which
      // _paintCells strokes inline. Drawn as the crossing net's wires
      // plus a per-cell stroked outline, all in the overlay's severity
      // colour. Skipped entirely when no Pro overlay is publishing
      // through schematicCrossingOverlayProvider.
      final crossing = _crossingOverlay;
      if (crossing != null && !crossing.isEmpty) {
        _paintCrossingOverlay(canvas, crossing, _lastLodBand, visibleRect);
      }
      // Annotation badges sit on top of the design and the crossing
      // outline, so a note on a crossing's flop is not hidden by the
      // outline it is likely to be about.
      final markers = _annotationMarkers;
      if (markers != null &&
          !markers.isEmpty &&
          AnnotationBadgeLayout.drawnIn(_lastLodBand)) {
        _paintAnnotationBadges(canvas, markers, visibleRect);
      }
      // Values from WaveCrux sit over the design so a value is never hidden
      // under a crossing outline or a badge; the overview band is too small
      // to read them.
      final values = _valueLabels;
      if (values != null &&
          values.isNotEmpty &&
          _lastLodBand != LodBand.overview) {
        _paintValueLabels(canvas, values, visibleRect);
      }
    }

    // Presence paints after everything, including the crossing overlay: a
    // colleague's pointer that can be hidden under the design is a pointer
    // that stops answering "where are they looking" exactly when the answer
    // matters. Unlike the passes above it also runs on an empty graph, so a
    // participant who has a design open still sees where the rest of the
    // room is while their own layout is still solving.
    final presence = _presenceOverlay;
    if (presence != null && !presence.isEmpty) {
      _paintPresenceOverlay(canvas, presence);
    }

    canvas.restore();

    stopwatch.stop();
    _frameNumber++;
    _statsSink.record(
      PaneRenderStats(
        frameNumber: _frameNumber,
        paintMicroseconds: stopwatch.elapsedMicroseconds,
        visibleCells: paintedCells,
        visibleEdges: paintedEdges,
        totalCells: _laidOut.graph.cells.length,
        totalEdges: _laidOut.graph.edges.length,
      ),
    );
  }

  // ── Viewport culling ───────────────────────────────────────────

  /// Design-space rectangle currently visible through the viewport.
  ///
  /// Inverts the paint transform (`design = (screen − offset) / zoom`,
  /// the same mapping the hit-tester uses) over the viewport rect
  /// `Offset.zero & size`, then inflates by [_cullMargin] so elements
  /// whose *drawn* extent slightly exceeds their bounds (pin stubs,
  /// selection strokes, boundary-port labels) are not clipped early.
  ///
  /// Returns [Rect.largest] (cull nothing) when culling is disabled or
  /// the zoom is degenerate, so every element paints.
  Rect _visibleDesignRect() {
    final zoom = _transform.zoom;
    if (!_cullingEnabled || zoom <= 0) return Rect.largest;
    final offset = _transform.offset;
    final left = -offset.dx / zoom;
    final top = -offset.dy / zoom;
    final right = (size.width - offset.dx) / zoom;
    final bottom = (size.height - offset.dy) / zoom;
    return Rect.fromLTRB(left, top, right, bottom).inflate(_cullMargin);
  }

  /// Design-space slop added around the visible rect before culling.
  /// Wide enough to cover a boundary-port label (drawn up to ~84 px to
  /// the left of an input port or the right of an output) plus
  /// stroke/stub overhang.
  static const double _cullMargin = 96;

  // ── Cell painting ──────────────────────────────────────────────

  int _paintCells(Canvas canvas, LodBand band, Rect visibleRect) {
    _pendingOutsideLabels.clear();
    if (band == LodBand.overview) {
      return _paintOverviewCells(canvas, visibleRect);
    }
    final symbolCtx = SymbolPaintContext.fromTheme(_theme);
    final labelStyle = (_theme.textTheme.labelSmall ?? const TextStyle())
        .copyWith(color: _theme.colorScheme.onSurface);
    final selectedCellIds = _selectedCellIds();
    // Hoisted out of _paintCellPinStubs, which is called once per cell:
    // building this set fresh per cell per frame was pure waste. Matches
    // the selectedCellIds treatment above.
    final selectedPortIds = _selectedPortIds();
    // Only the cells the scene index says may be on screen, in scope order;
    // the cull test below still decides. See [SchematicSceneIndex].
    final scene = SchematicSceneIndex.of(_laidOut);
    final cells = scene.cells;
    final nodes = scene.cellNodes;
    final candidates = scene.cellsIn(visibleRect);
    final candidateCount = candidates?.length ?? cells.length;
    var count = 0;
    for (var k = 0; k < candidateCount; k++) {
      final i = candidates == null ? k : candidates[k];
      final cell = cells[i];
      final position = nodes[i];
      final rect = Rect.fromLTWH(
        position.bounds.x,
        position.bounds.y,
        position.bounds.width,
        position.bounds.height,
      );
      // Viewport cull: skip cells entirely outside the visible design
      // rect. The clipRect at paint() would discard their draw calls
      // anyway, but skipping here also avoids the per-cell symbol +
      // label build cost — the point of culling.
      if (!visibleRect.overlaps(rect)) continue;
      final isHighlighted =
          _overlay.isEmpty || _overlay.highlightsCell(cell.id);
      // Filter-view hide mode: skip non-highlighted cells entirely
      // when a [TraceOverlay] is active. Selection still wins so the
      // user can keep a selection visible even outside the overlay.
      final isSelected = selectedCellIds.contains(cell.id);
      if (_filterViewMode &&
          !_overlay.isEmpty &&
          !isHighlighted &&
          !isSelected) {
        continue;
      }
      canvas
        ..save()
        ..translate(rect.left, rect.top);
      // A cell that is POSITIVELY in the active cone (overlay non-empty and
      // this cell highlighted) — as opposed to `isHighlighted`, which is
      // also true when there is no overlay at all. The mid/detail symbol
      // body is painted identically regardless of cone membership, so
      // without a positive accent the cone cells were barely distinguishable
      // from the dimmed rest at normal zoom.
      final isConeCell = !_overlay.isEmpty && isHighlighted;
      // The overview band returned above; this loop draws the mid and
      // detail bands, which share the symbol body and differ in labels.
      _cellBodyPainterFactory(cell)(canvas, rect.size, symbolCtx);
      final anchoredPins = _laidOut.symbolCells[cell.id];
      // A cell-library flip-flop marks its clock pins, each with a wedge
      // where the layout put the pin. A custom symbol draws its own.
      if (anchoredPins == null && cell.hasClockPins) {
        paintSymbolShape(
          canvas,
          clockWedgeShapes(cell, rect.width, rect.height, position.ports),
          symbolCtx,
        );
      }
      if (band == LodBand.detail) {
        if (anchoredPins == null) {
          _paintCellLabel(canvas, rect.size, cell, labelStyle, band);
        } else {
          _paintSymbolPinNames(
            canvas,
            cell,
            position,
            anchoredPins,
            labelStyle,
            band,
          );
          _pendingOutsideLabels.add(
            _OutsideLabel(cell, rect, isHighlighted: isHighlighted),
          );
        }
      }
      // Accent the cone cell in ALL bands (drawn under any selection
      // overlay so a selected cone cell still reads as selected). With
      // several traces on show, in the colours of the traces that reach it.
      if (isConeCell) {
        if (_overlay.hasSeveralTraces) {
          _paintCellTraceAccent(canvas, rect.size, cell.id);
        } else {
          _paintCellConeAccent(canvas, rect.size);
        }
      }
      if (isSelected) {
        _paintCellSelectionOverlay(canvas, rect.size);
      }
      canvas.restore();
      _paintCellPinStubs(
        canvas,
        cell,
        position,
        isHighlighted,
        selectedPortIds,
        band,
      );
      if (!isHighlighted) {
        _paintDimVeil(canvas, rect);
      }
      count++;
    }
    return count;
  }

  /// The overview band's cells: solid rectangles coloured by cell family,
  /// every one on screen filled with one `drawVertices` call, the dim veils
  /// of an active overlay with a second, and the few cone or selection
  /// accents drawn on their own between the two. The per-cell sequence the
  /// other bands issue (save, translate, fill, accents, restore, veil) cost
  /// four engine calls a cell, and at this zoom tens of thousands of cells
  /// are on screen; the batches turn that into Dart arithmetic over typed
  /// arrays and a handful of calls. Layering is unchanged: cells do not
  /// overlap, so fills under accents under veils composites per cell as
  /// before.
  ///
  /// Never lets a cell fall below its device-pixel floor: the canvas is
  /// scaled by the zoom, so the floor in design units is the pixel count
  /// divided by it (see [SchematicViewportLimits.overviewMinCellPx]).
  int _paintOverviewCells(Canvas canvas, Rect visibleRect) {
    final zoom = _transform.zoom;
    final floor = zoom > 0
        ? SchematicViewportLimits.overviewMinCellPx / zoom
        : 0.0;
    final selectedCellIds = _selectedCellIds();
    final scene = SchematicSceneIndex.of(_laidOut);
    final cells = scene.cells;
    final nodes = scene.cellNodes;
    final candidates = scene.cellsIn(visibleRect);
    final candidateCount = candidates?.length ?? cells.length;
    final fills = OverviewRectBatch(candidateCount);
    final veils = OverviewRectBatch();
    final accented = <int>[];
    var count = 0;
    for (var k = 0; k < candidateCount; k++) {
      final i = candidates == null ? k : candidates[k];
      final cell = cells[i];
      final rect = _nodeRect(nodes[i]);
      if (!visibleRect.overlaps(rect)) continue;
      final isHighlighted =
          _overlay.isEmpty || _overlay.highlightsCell(cell.id);
      final isSelected = selectedCellIds.contains(cell.id);
      if (_filterViewMode &&
          !_overlay.isEmpty &&
          !isHighlighted &&
          !isSelected) {
        continue;
      }
      fills.add(
        rect,
        _overviewColorFor(cell.kind, isHighlighted),
        floor: floor,
      );
      if ((!_overlay.isEmpty && isHighlighted) || isSelected) accented.add(i);
      if (!isHighlighted) veils.add(rect, NetcruxColors.overlayDimVeil);
      count++;
    }
    fills.paint(canvas);
    for (final i in accented) {
      final cell = cells[i];
      final rect = _nodeRect(nodes[i]);
      canvas
        ..save()
        ..translate(rect.left, rect.top);
      if (!_overlay.isEmpty && _overlay.highlightsCell(cell.id)) {
        if (_overlay.hasSeveralTraces) {
          _paintCellTraceAccent(canvas, rect.size, cell.id);
        } else {
          _paintCellConeAccent(canvas, rect.size);
        }
      }
      if (selectedCellIds.contains(cell.id)) {
        _paintCellSelectionOverlay(canvas, rect.size);
      }
      canvas.restore();
    }
    veils.paint(canvas);
    return count;
  }

  Color _overviewColorFor(CellKind kind, bool isHighlighted) {
    final base = switch (kind) {
      CellKind.andGate || CellKind.nandGate => Colors.lightBlueAccent.shade100,
      CellKind.orGate ||
      CellKind.norGate ||
      CellKind.xorGate ||
      CellKind.xnorGate => Colors.lightGreenAccent.shade100,
      CellKind.notGate || CellKind.buffer => Colors.pinkAccent.shade100,
      CellKind.mux => Colors.orangeAccent.shade100,
      CellKind.flipFlop => Colors.purpleAccent.shade100,
      CellKind.latch => Colors.tealAccent.shade100,
      CellKind.generic => _theme.colorScheme.surfaceContainerHighest,
    };
    return isHighlighted ? base : base.withValues(alpha: 0.35);
  }

  void _paintCellLabel(
    Canvas canvas,
    Size size,
    SchematicCell cell,
    TextStyle style,
    LodBand band,
  ) {
    // Memoized per (cell, band): the layout is stable for a given
    // NetlistLayout + theme, so we lay it out once and just re-paint it
    // each frame. The cache is disposed when the layout or theme changes.
    //
    // A long name keeps its tail: in a flat netlist every cell name carries
    // the same dotted path, and the end is what tells two cells apart.
    final painter = _labelLayout(
      'c:${cell.id}:${band.name}',
      cell.displayLabel,
      style,
      size.width - 8,
      elideStart: true,
    );
    painter.paint(
      canvas,
      Offset(
        (size.width - painter.width) / 2,
        (size.height - painter.height) / 2,
      ),
    );
  }

  /// Labels of custom-symbol cells collected by [_paintCells] for
  /// [_paintOutsideCellLabels], which draws them after the wires.
  final List<_OutsideLabel> _pendingOutsideLabels = <_OutsideLabel>[];

  /// Paints the label of every cell drawn with a custom symbol outside its
  /// drawing: centred below the node, or above it when a neighbouring cell
  /// or module port occupies the space below and none occupies the space
  /// above. A surface-coloured backing keeps it legible over wires.
  void _paintOutsideCellLabels(Canvas canvas) {
    if (_pendingOutsideLabels.isEmpty) return;
    final style = (_theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      color: _theme.colorScheme.onSurface,
    );
    final backing = Paint()
      ..color = _theme.colorScheme.surface.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    for (final label in _pendingOutsideLabels) {
      final cellRect = label.rect;
      final painter = _labelLayout(
        'o:${label.cell.id}',
        label.cell.displayLabel,
        style,
        math.max(cellRect.width, SchematicDetailMarks.outsideLabelMinWidth),
        elideStart: true,
      );
      final rect = outsideLabelRect(
        cellRect,
        Size(painter.width, painter.height),
        isFree: (candidate) => _isFreeOfOtherNodes(candidate, label.cell.id),
      );
      canvas.drawRect(rect.inflate(1), backing);
      painter.paint(canvas, rect.topLeft);
      if (!label.isHighlighted) _paintDimVeil(canvas, rect.inflate(1));
    }
    _pendingOutsideLabels.clear();
  }

  /// Paints each value at the WaveCrux cursor just above and to the right of
  /// its anchor on the wire, on the surface-coloured backing the outside
  /// cell labels use, in the primary colour so a value reads apart from a
  /// name. A label whose anchor is off screen is skipped.
  void _paintValueLabels(
    Canvas canvas,
    List<SchematicValueLabel> labels,
    Rect visibleRect,
  ) {
    final style = (_theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      color: _theme.colorScheme.primary,
    );
    final backing = Paint()
      ..color = _theme.colorScheme.surface.withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    for (final label in labels) {
      final anchor = Offset(label.x, label.y);
      if (!visibleRect.contains(anchor)) continue;
      final painter = _labelLayout(
        'v:${label.text}',
        label.text,
        style,
        SchematicValueLabel.maxWidth,
      );
      final rect = Rect.fromLTWH(
        anchor.dx + SchematicValueLabel.gap,
        anchor.dy - SchematicValueLabel.gap - painter.height,
        painter.width,
        painter.height,
      );
      canvas.drawRect(rect.inflate(1), backing);
      painter.paint(canvas, rect.topLeft);
    }
  }

  /// Whether [rect] overlaps no cell other than [selfId] and no module port.
  bool _isFreeOfOtherNodes(Rect rect, String selfId) {
    final scene = SchematicSceneIndex.of(_laidOut);
    final cells =
        scene.cellsIn(rect) ?? List<int>.generate(scene.cells.length, (i) => i);
    for (final i in cells) {
      if (scene.cells[i].id == selfId) continue;
      if (_nodeRect(scene.cellNodes[i]).overlaps(rect)) return false;
    }
    final ports =
        scene.boundaryPortsIn(rect) ??
        List<int>.generate(scene.boundaryPorts.length, (i) => i);
    for (final i in ports) {
      if (_nodeRect(scene.boundaryPortNodes[i]).overlaps(rect)) return false;
    }
    return true;
  }

  static Rect _nodeRect(NodePosition node) => Rect.fromLTWH(
    node.bounds.x,
    node.bounds.y,
    node.bounds.width,
    node.bounds.height,
  );

  /// Where the outside label of a cell at [cellRect] goes, for a label of
  /// [labelSize]: the rule of [outsideLabelBox], which the SVG export
  /// follows too.
  @visibleForTesting
  static Rect outsideLabelRect(
    Rect cellRect,
    Size labelSize, {
    required bool Function(Rect candidate) isFree,
  }) {
    Rect rectOf(BoundingBox b) => Rect.fromLTWH(b.x, b.y, b.width, b.height);
    return rectOf(
      outsideLabelBox(
        BoundingBox(
          x: cellRect.left,
          y: cellRect.top,
          width: cellRect.width,
          height: cellRect.height,
        ),
        labelSize.width,
        labelSize.height,
        isFree: (candidate) => isFree(rectOf(candidate)),
      ),
    );
  }

  /// Inset of a pin name from the edge of a symbol's drawing.
  static const double _pinNameInset = SchematicDetailMarks.pinNameInset;

  /// Names each pin of a custom-symbol [cell] that a symbol anchor names
  /// exactly ([anchoredPins]), just inside the drawing beside the pin, on
  /// the pin's face: left-aligned against the west edge, right-aligned
  /// against the east, centred under the north edge and above the south.
  /// Detail band only. A pin no anchor names gets no name.
  void _paintSymbolPinNames(
    Canvas canvas,
    SchematicCell cell,
    NodePosition position,
    Set<String> anchoredPins,
    TextStyle labelStyle,
    LodBand band,
  ) {
    if (anchoredPins.isEmpty) return;
    final width = position.bounds.width;
    final height = position.bounds.height;
    // A line exactly as tall as the type. The theme's label style carries
    // Material's 1.45 line height, which made each name's box 12.8 units
    // tall against pins that may sit [symbolPinPitch] (10) apart, so the
    // backing of every name overlapped the one above it (netcrux#81).
    final style = labelStyle.copyWith(
      fontSize: (labelStyle.fontSize ?? 11) * 0.8,
      height: 1,
    );
    final backing = Paint()
      ..color = _theme.colorScheme.surface.withValues(alpha: 0.7)
      ..style = PaintingStyle.fill;
    for (final port in cell.ports) {
      if (!anchoredPins.contains(port.name)) continue;
      final box = position.ports[port.id];
      if (box == null) continue;
      final cx = box.x + box.width / 2;
      final cy = box.y + box.height / 2;
      final face = symbolPinFace(box, width, height);
      final vertical =
          face == SchematicPortSide.west || face == SchematicPortSide.east;
      final painter = _labelLayout(
        'p:${port.id}:${band.name}',
        port.name,
        style,
        math.max(1, (vertical ? width / 2 : width) - 2 * _pinNameInset),
      );
      final origin = switch (face) {
        SchematicPortSide.west => Offset(
          _pinNameInset,
          cy - painter.height / 2,
        ),
        SchematicPortSide.east => Offset(
          width - _pinNameInset - painter.width,
          cy - painter.height / 2,
        ),
        SchematicPortSide.north => Offset(
          cx - painter.width / 2,
          _pinNameInset,
        ),
        SchematicPortSide.south => Offset(
          cx - painter.width / 2,
          height - _pinNameInset - painter.height,
        ),
      };
      canvas.drawRect(
        (origin & Size(painter.width, painter.height)).inflate(0.5),
        backing,
      );
      painter.paint(canvas, origin);
    }
  }

  /// The face of a symbol node that a pin [box] (relative to the node, of
  /// [width] by [height]) sits on; see the shared `symbolPinFace`.
  @visibleForTesting
  static SchematicPortSide symbolPinFace(
    BoundingBox box,
    double width,
    double height,
  ) => shapes.symbolPinFace(box, width, height);

  /// Positive cone-of-influence highlight: an azure tint + outline drawn
  /// over a cone cell's body in every LOD band. Distinct hue from the amber
  /// selection overlay so a cone cell and a selected cell never read the
  /// same. See [NetcruxColors.coneAccent] / [NetcruxColors.coneFillTint].
  void _paintCellConeAccent(Canvas canvas, Size size) {
    final tint = Paint()
      ..color = NetcruxColors.coneFillTint
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = NetcruxColors.coneAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final rect = Offset.zero & size;
    canvas
      ..drawRect(rect, tint)
      ..drawRect(rect, stroke);
  }

  /// The cone accent of a cell while several traces are on show: reached by
  /// one trace, that trace's colour as the tint and the outline, as
  /// [_paintCellConeAccent] draws the one cone; reached by several, a neutral
  /// tint and a striped outline just outside the cell, one stripe per trace
  /// colour in turn, so a shared cell reads as shared at a glance.
  void _paintCellTraceAccent(Canvas canvas, Size size, String cellId) {
    final colors = <Color>[
      for (final layer in _overlay.layersOfCell(cellId))
        traceLayerColor(_overlay, layer, _theme.brightness),
    ];
    if (colors.isEmpty) {
      _paintCellConeAccent(canvas, size);
      return;
    }
    final rect = Offset.zero & size;
    if (colors.length == 1) {
      canvas
        ..drawRect(
          rect,
          Paint()
            ..color = colors.single.withValues(alpha: 0.2)
            ..style = PaintingStyle.fill,
        )
        ..drawRect(
          rect,
          Paint()
            ..color = colors.single
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      return;
    }
    canvas.drawRect(
      rect,
      Paint()
        ..color = _theme.colorScheme.onSurface.withValues(alpha: 0.12)
        ..style = PaintingStyle.fill,
    );
    strokeStriped(
      canvas,
      Path()..addRect(rect.inflate(kTraceOutlineGap)),
      colors,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = kTraceOutlineWidth,
    );
  }

  /// The colours of the traces that light wire [edgeId], oldest first. The
  /// wire into a summary box is in no trace itself ([_isLitSummaryWire]); it
  /// takes the colours of the traces that light the box.
  List<Color> _traceColorsOfEdge(String edgeId) {
    var layers = _overlay.layersOfEdge(edgeId);
    if (layers.isEmpty) {
      final summary = _laidOut.layout.findFanoutSummaryOfWire(edgeId);
      if (summary != null) {
        layers = <TraceLayer>[
          for (final layer in _overlay.layers)
            if (summary.edgeIds.any(layer.members.highlightsEdge)) layer,
        ];
      }
    }
    if (layers.isEmpty) return const <Color>[NetcruxColors.coneAccent];
    return <Color>[
      for (final layer in layers)
        traceLayerColor(_overlay, layer, _theme.brightness),
    ];
  }

  void _paintCellSelectionOverlay(Canvas canvas, Size size) {
    final tint = Paint()
      ..color = NetcruxColors.selectionFillTint
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = NetcruxColors.selectionAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    final rect = Offset.zero & size;
    canvas
      ..drawRect(rect, tint)
      ..drawRect(rect, stroke);
  }

  void _paintCellPinStubs(
    Canvas canvas,
    SchematicCell cell,
    NodePosition position,
    bool isHighlighted,
    Set<String> selectedPortIds,
    LodBand band,
  ) {
    final stubPaint = Paint()
      ..color = isHighlighted
          ? _theme.colorScheme.primary
          : NetcruxColors.overlayDimStroke
      ..style = PaintingStyle.fill;
    final selPaint = Paint()
      ..color = NetcruxColors.selectionAccent
      ..style = PaintingStyle.fill;
    final undrivenPaint = Paint()
      ..color = isHighlighted
          ? _theme.colorScheme.error
          : NetcruxColors.overlayDimStroke
      ..style = PaintingStyle.fill;
    for (final port in cell.ports) {
      final box = position.ports[port.id];
      if (box == null) continue;
      final cx = position.bounds.x + box.x + box.width / 2;
      final cy = position.bounds.y + box.y + box.height / 2;
      final isSelectedPort = selectedPortIds.contains(port.id);
      final tie = port.tie;
      if (tie.kind == PinTieKind.constant || tie.kind == PinTieKind.undriven) {
        // The stub leaves the pin away from the body: leftwards from a pin
        // on the west half of the cell, rightwards from one on the east.
        final outward = tieStubOutward(box, position.bounds.width);
        _paintTieStub(
          canvas,
          port,
          Offset(cx, cy),
          outward,
          isHighlighted,
          band,
        );
      }
      final dotPaint = isSelectedPort
          ? selPaint
          : tie.kind == PinTieKind.undriven
          ? undrivenPaint
          : stubPaint;
      canvas.drawCircle(
        Offset(cx, cy),
        isSelectedPort
            ? SchematicDetailMarks.selectedPinDotRadius
            : SchematicDetailMarks.pinDotRadius,
        dotPaint,
      );
      // A trace that follows the signal across module boundaries rings the
      // pin of a submodule instance it enters, wherever pins are drawn.
      if (_overlay.leavesAt(port.id)) {
        canvas.drawCircle(
          Offset(cx, cy),
          SchematicDetailMarks.leavingPinRingRadius,
          _leavingMarkPaint(),
        );
      }
    }
  }

  /// The stroke of the mark on a pin or module port where a trace leaves
  /// the scope: the cone accent, so it reads as part of the trace.
  Paint _leavingMarkPaint() => Paint()
    ..color = NetcruxColors.coneAccent
    ..style = PaintingStyle.stroke
    ..strokeWidth = SchematicDetailMarks.leavingPinRingWidth;

  /// Design-space length of the stub drawn out of a constant-tied or
  /// undriven pin; see [SchematicDetailMarks.tieStubLength].
  static const double _tieStubLength = SchematicDetailMarks.tieStubLength;

  /// Draws the stub of a pin whose [SchematicPort.tie] is a constant or
  /// undriven, from [pin] towards [outward] (`-1` left, `1` right).
  ///
  /// A constant gets a stub in the muted wire colour, labelled with its
  /// value in the detail band. An undriven input gets a stub in the theme's
  /// error colour ending in an open ring, the mark of a pin left floating;
  /// it needs no text to read at any zoom the stub is drawn at.
  void _paintTieStub(
    Canvas canvas,
    SchematicPort port,
    Offset pin,
    double outward,
    bool isHighlighted,
    LodBand band,
  ) {
    final undriven = port.tie.kind == PinTieKind.undriven;
    final colour = !isHighlighted
        ? NetcruxColors.overlayDimStroke
        : undriven
        ? _theme.colorScheme.error
        : _theme.colorScheme.onSurfaceVariant;
    final stroke = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = undriven
          ? SchematicDetailMarks.undrivenStubWidth
          : SchematicDetailMarks.constantStubWidth;
    final end = pin.translate(outward * _tieStubLength, 0);
    canvas.drawLine(pin, end, stroke);
    if (undriven) {
      const ring = SchematicDetailMarks.undrivenRingRadius;
      canvas.drawCircle(end.translate(outward * ring, 0), ring, stroke);
      return;
    }
    final text = port.tie.constantText;
    if (band != LodBand.detail || text == null) return;
    final painter = _labelLayout(
      't:${port.id}:${band.name}:$isHighlighted',
      text,
      (_theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
        color: colour,
        fontSize: SchematicDetailMarks.tieLabelFontSize,
        height: 1,
      ),
      28,
    );
    const gap = SchematicDetailMarks.tieLabelGap;
    final dx = outward < 0 ? end.dx - gap - painter.width : end.dx + gap;
    painter.paint(canvas, Offset(dx, end.dy - painter.height / 2));
  }

  void _paintDimVeil(Canvas canvas, Rect rect) {
    final veil = Paint()
      ..color = NetcruxColors.overlayDimVeil
      ..style = PaintingStyle.fill;
    canvas.drawRect(rect, veil);
  }

  // ── Edge painting ──────────────────────────────────────────────

  /// Stroke width for [band]: [other] outside the overview band; inside it
  /// [overview], but never thinner than [minDevicePx] on screen, so wires
  /// survive the zoom a huge scope fits at
  /// (see [SchematicViewportLimits.overviewMinWirePx]).
  double _strokeWidth(
    LodBand band, {
    required double overview,
    required double other,
    double minDevicePx = SchematicViewportLimits.overviewMinWirePx,
  }) {
    if (band != LodBand.overview) return other;
    final zoom = _transform.zoom;
    return zoom > 0 ? math.max(overview, minDevicePx / zoom) : overview;
  }

  int _paintEdges(Canvas canvas, LodBand band, Rect visibleRect) {
    final basePaint = Paint()
      ..color = _theme.colorScheme.onSurfaceVariant
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth(band, overview: 0.6, other: 1.2)
      ..strokeCap = StrokeCap.round;
    // Selected wires paint in two passes — a wide semi-transparent amber
    // glow underlay, then a bright near-white core on top — so a selected
    // net (especially a multi-strand bus) is unmistakable against the
    // warm-gold default wires without the user having to zoom in. Both
    // widths scale down in the overview band to stay proportional.
    final selectedGlowPaint = Paint()
      ..color = NetcruxColors.selectedWireGlow
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth(
        band,
        overview: 3.6,
        other: 7.2,
        minDevicePx: 3,
      )
      ..strokeCap = StrokeCap.round;
    final selectedCorePaint = Paint()
      ..color = NetcruxColors.selectedWireCore
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth(
        band,
        overview: 1.8,
        other: 3.6,
        minDevicePx: 1.5,
      )
      ..strokeCap = StrokeCap.round;
    final dimPaint = Paint()
      ..color = NetcruxColors.overlayDimStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth(band, overview: 0.8, other: 0.8)
      ..strokeCap = StrokeCap.round;
    // Positive accent for a cone/trace-highlighted wire (overlay active).
    // Colors the cone's wiring so the highlighted sub-graph reads as a
    // connected cone, not merely "the wires that weren't dimmed".
    final conePaint = Paint()
      ..color = NetcruxColors.coneAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth(band, overview: 1, other: 2)
      ..strokeCap = StrokeCap.round;
    // With several traces on show, a wire one trace lights is stroked in that
    // trace's colour at the cone width; a wire several light is striped in
    // their colours, with butt ends so the stripes do not run into each
    // other.
    final traceSolidPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = conePaint.strokeWidth
      ..strokeCap = StrokeCap.round;
    final traceStripePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = conePaint.strokeWidth
      ..strokeCap = StrokeCap.butt;
    final zoom = _transform.zoom;
    // Stripes never shorter than four device pixels, so they still read as
    // stripes in the overview band.
    final stripeLength = zoom > 0
        ? math.max(kTraceStripeLength, 4 / zoom)
        : kTraceStripeLength;
    void strokeTrace(Path path, List<Color> colors) => strokeStriped(
      canvas,
      path,
      colors,
      colors.length > 1 ? traceStripePaint : traceSolidPaint,
      stripeLength: stripeLength,
    );
    final traceWires = <(Path, List<Color>)>[];
    final selectedEdgeIds = _selectedEdgeIds();
    final selectedWireNetIds = _selectedWireNetIds();
    final dashedNets = _laidOut.layout.dashedNetIds;
    // By the net the wire is drawn with: a wire of another module in a
    // crossing cone carries its drawn net in the graph, not in its id.
    bool isDashed(EdgeRoute edge) =>
        dashedNets.isNotEmpty && dashedNets.contains(_drawnNetIdOf(edge));
    final activityOverride = _netActivityColorOverride;
    // While activity coloring is shown, a wire it has no color for recedes,
    // so it cannot be taken for a colored one.
    final uncoloredPaint = activityOverride == null
        ? basePaint
        : (Paint()
            ..color = ActivityColorScheme.uncoloredWire(
              _theme.colorScheme.onSurfaceVariant,
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = _strokeWidth(band, overview: 0.6, other: 1.2)
            ..strokeCap = StrokeCap.round);
    // Only the wires the scene index says may be on screen, in layout order;
    // their bounds are computed once per layout rather than every frame.
    final scene = SchematicSceneIndex.of(_laidOut);
    final wires = scene.wires;
    final candidates = scene.wiresIn(visibleRect);
    final candidateCount = candidates?.length ?? wires.length;
    // The overview band strokes its wires in batches, one call per paint;
    // see [_paintOverviewEdges].
    final overview = band == LodBand.overview
        ? _OverviewWireBatches(
            capacity: candidateCount,
            withActivity: activityOverride != null,
          )
        : null;
    var count = 0;
    for (var k = 0; k < candidateCount; k++) {
      final i = candidates == null ? k : candidates[k];
      final edge = wires[i];
      // Viewport cull: skip edges whose polyline bounding box is wholly
      // outside the visible design rect.
      if (!visibleRect.overlaps(scene.wireBounds(i))) continue;
      final isHighlighted =
          _overlay.isEmpty ||
          _overlay.highlightsEdge(edge.id) ||
          _isLitSummaryWire(edge.id);
      // A wire selection matches on net id (stable across the layout /
      // graph id-counter divergence) as well as the raw edge id (which a
      // direct canvas hit-test supplies). See [_selectedWireNetIds].
      final edgeNetId = selectedWireNetIds.isEmpty ? null : _drawnNetIdOf(edge);
      final isSelected =
          selectedEdgeIds.contains(edge.id) ||
          (edgeNetId != null && selectedWireNetIds.contains(edgeNetId));
      // Filter-view hide mode: skip non-highlighted edges entirely
      // when a [TraceOverlay] is active. Selection still wins.
      if (_filterViewMode &&
          !_overlay.isEmpty &&
          !isHighlighted &&
          !isSelected) {
        continue;
      }
      if (overview != null) {
        // Overview: file the polyline under its paint; the batches are
        // stroked after the loop, in the same classes as the per-wire
        // branches below.
        final activityBatches = overview.activity;
        final activityColor = activityBatches == null
            ? null
            : activityOverride?[edge.id];
        final OverviewLineBatch batch;
        if (isSelected) {
          batch = overview.selected;
        } else if (!isHighlighted) {
          batch = overview.dim;
        } else if (activityBatches != null && activityColor != null) {
          batch = activityBatches.putIfAbsent(
            activityColor,
            OverviewLineBatch.new,
          );
        } else if (_overlay.hasSeveralTraces) {
          // Few wires, each in its own colours: stroked one by one after
          // the batches, under the selection.
          traceWires.add((
            _polylinePath(edge.points),
            _traceColorsOfEdge(edge.id),
          ));
          count++;
          continue;
        } else if (!_overlay.isEmpty) {
          batch = overview.cone;
        } else {
          batch = overview.base;
        }
        batch.addPolyline(edge.points);
        count++;
        continue;
      }
      final path = _polylinePath(edge.points);
      // Selected wires: glow underlay + bright core, drawn on top of
      // everything else so the selection reads at a glance. Every drawn
      // edge of a selected net matches (see [_selectedWireNetIds]), so a
      // multi-bit bus lights all its strands.
      if (isSelected) {
        canvas
          ..drawPath(path, selectedGlowPaint)
          ..drawPath(path, selectedCorePaint);
        count++;
        continue;
      }
      final Paint paint;
      if (!isHighlighted) {
        paint = dimPaint;
      } else {
        final activityColor = activityOverride?[edge.id];
        if (activityColor != null) {
          // Net-activity color override extension point: when
          // the Pro overlay publishes a per-edge color, render the
          // wire at that color *in place of* the default base paint.
          // Allocated per-edge because the color varies per edge —
          // pooling buys nothing here.
          paint = Paint()
            ..color = activityColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = _strokeWidth(band, overview: 1, other: 2)
            ..strokeCap = StrokeCap.round;
        } else if (_overlay.hasSeveralTraces) {
          // Several traces on show: the wire in the colours of the traces
          // that light it, striped where they share it.
          final colors = _traceColorsOfEdge(edge.id);
          strokeTrace(
            colors.length == 1 && isDashed(edge) ? dashedPath(path) : path,
            colors,
          );
          count++;
          continue;
        } else if (!_overlay.isEmpty) {
          // Highlighted wire under an active cone/trace overlay: paint it
          // in the cone accent so the cone's wiring pops.
          paint = conePaint;
        } else {
          paint = uncoloredPaint;
        }
      }
      // A net with a summary box is drawn dashed: some of its sinks have no
      // wire of their own. A selected wire stays solid, so the selection
      // reads at a glance.
      canvas.drawPath(isDashed(edge) ? dashedPath(path) : path, paint);
      count++;
    }
    if (overview != null) {
      _paintOverviewEdges(
        canvas,
        overview,
        base: uncoloredPaint,
        dim: dimPaint,
        cone: conePaint,
        activityWidth: _strokeWidth(band, overview: 1, other: 2),
        selectedGlow: selectedGlowPaint,
        selectedCore: selectedCorePaint,
        beforeSelected: () {
          for (final (path, colors) in traceWires) {
            strokeTrace(path, colors);
          }
        },
      );
    }
    return count;
  }

  /// [points] as one open path.
  static Path _polylinePath(List<LayoutPoint> points) {
    final path = Path()..moveTo(points.first.x, points.first.y);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].x, points[i].y);
    }
    return path;
  }

  /// Strokes the overview band's wire [batches]: one `drawRawPoints` call
  /// per paint instead of a `Path` and a `drawPath` per wire, which at this
  /// zoom is tens of thousands of wires a frame. Selected wires are stroked
  /// last, glow then core, so the selection reads over everything else.
  void _paintOverviewEdges(
    Canvas canvas,
    _OverviewWireBatches batches, {
    required Paint base,
    required Paint dim,
    required Paint cone,
    required double activityWidth,
    required Paint selectedGlow,
    required Paint selectedCore,
    VoidCallback? beforeSelected,
  }) {
    batches.base.paint(canvas, base);
    batches.dim.paint(canvas, dim);
    batches.cone.paint(canvas, cone);
    final activity = batches.activity;
    if (activity != null) {
      for (final entry in activity.entries) {
        entry.value.paint(
          canvas,
          Paint()
            ..color = entry.key
            ..style = PaintingStyle.stroke
            ..strokeWidth = activityWidth
            ..strokeCap = StrokeCap.round,
        );
      }
    }
    beforeSelected?.call();
    batches.selected
      ..paint(canvas, selectedGlow)
      ..paint(canvas, selectedCore);
  }

  // ── Summary boxes of high-fanout nets ───────────────────────────

  /// Whether [summary] is lit by the trace overlay: some wire of a sink it
  /// stands for is in the overlay. Its box and its own wire share this test.
  bool _isLitSummary(FanoutSummary summary) =>
      summary.edgeIds.any(_overlay.highlightsEdge);

  /// Whether [edgeId] is the wire into a summary box the trace overlay
  /// lights ([_isLitSummary]): that wire is never in the overlay itself, so
  /// without this it would be dimmed, or hidden in filter view, while its
  /// box is lit.
  bool _isLitSummaryWire(String edgeId) {
    final summary = _laidOut.layout.findFanoutSummaryOfWire(edgeId);
    return summary != null && _isLitSummary(summary);
  }

  /// Draws each summary box of a high-fanout net
  /// ([NetlistLayout.fanoutSummaries]) as a small stack of cards, the front
  /// one labelled with its group and count (`DFF ×812`) outside the
  /// overview band. A box is dimmed under a trace overlay that lights none
  /// of its sinks' wires, and skipped in filter view.
  void _paintFanoutSummaries(Canvas canvas, LodBand band, Rect visibleRect) {
    final summaries = _laidOut.layout.fanoutSummaries;
    if (summaries.isEmpty) return;
    final fill = Paint()
      ..color = _theme.colorScheme.surfaceContainerHigh
      ..style = PaintingStyle.fill;
    final outline = Paint()
      ..color = _theme.colorScheme.onSurfaceVariant
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth(band, overview: 0.6, other: 1);
    final labelStyle = (_theme.textTheme.labelSmall ?? const TextStyle())
        .copyWith(color: _theme.colorScheme.onSurface);
    for (final summary in summaries) {
      final node = _laidOut.layout.findNode(summary.id);
      if (node == null) continue;
      final rect = _nodeRect(node);
      if (!visibleRect.overlaps(rect)) continue;
      final isHighlighted = _overlay.isEmpty || _isLitSummary(summary);
      if (_filterViewMode && !_overlay.isEmpty && !isHighlighted) continue;
      // The card behind says the box stands for more than one sink.
      final back = RRect.fromRectAndRadius(
        rect.shift(const Offset(3, -3)),
        const Radius.circular(3),
      );
      final front = RRect.fromRectAndRadius(rect, const Radius.circular(3));
      canvas
        ..drawRRect(back, fill)
        ..drawRRect(back, outline)
        ..drawRRect(front, fill)
        ..drawRRect(front, outline);
      if (band != LodBand.overview) {
        final label = _fanoutLabel(summary);
        final painter = _labelLayout(
          'fanout:${summary.id}:$label',
          label,
          labelStyle,
          math.max(1, rect.width - 8),
        );
        painter.paint(
          canvas,
          Offset(
            rect.left + (rect.width - painter.width) / 2,
            rect.top + (rect.height - painter.height) / 2,
          ),
        );
      }
      if (!isHighlighted) _paintDimVeil(canvas, rect);
    }
  }

  // ── Boundary port painting ──────────────────────────────────────

  /// Draws the frames of the modules a cone view crossed into, outer frames
  /// first so an inner frame lies on top: an outline on a faint fill, the
  /// title `<instance> (<module>)` in the top-left corner and, in the detail
  /// band, each pin on the frame's edge with its name just inside. A frame
  /// selected (its instance, or one of its pins) takes the selection accent.
  /// Nothing to do for any other layout.
  void _paintConeFrames(Canvas canvas, LodBand band, Rect visibleRect) {
    final frames = _laidOut.cone?.frames;
    if (frames == null || frames.isEmpty) return;
    final colors = _theme.colorScheme;
    final fill = Paint()
      ..color = colors.onSurface.withValues(alpha: 0.03)
      ..style = PaintingStyle.fill;
    final outline = Paint()
      ..color = colors.outlineVariant
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final selectedOutline = Paint()
      ..color = NetcruxColors.selectionAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final pinPaint = Paint()
      ..color = colors.tertiary
      ..style = PaintingStyle.fill;
    final style = (_theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      color: colors.onSurfaceVariant,
    );
    final selectedPinPaint = Paint()
      ..color = NetcruxColors.selectionAccent
      ..style = PaintingStyle.fill;
    final selected = _selectedCellIds();
    final selectedPins = _selectedPortIds();
    // A port of the cone's own scope selected in it (`port:clk`, no origin;
    // the cone's root, often) is the pin on that scope's frame when the
    // cone climbed above it: the outer scope's ports are drawn under other
    // ids (`coneDrawing`), so the pin is the only place it is drawn.
    final ownScope = _laidOut.cone?.request.scope;
    final selectedOwnPorts = _selectedBoundaryPortIds();
    for (final frame in frames) {
      final node = _laidOut.layout.findNode(frame.id);
      if (node == null) continue;
      final b = node.bounds;
      final rect = Rect.fromLTWH(b.x, b.y, b.width, b.height);
      if (!visibleRect.overlaps(rect)) continue;
      canvas
        ..drawRect(rect, fill)
        ..drawRect(
          rect,
          selected.contains(frame.id) ? selectedOutline : outline,
        );
      final own = frame.scope == ownScope;
      for (final pin in frame.pins) {
        final box = node.ports[pin.id];
        if (box == null) continue;
        final lit =
            selectedPins.contains(pin.id) ||
            (own && selectedOwnPorts.contains('port:${pin.name}'));
        canvas.drawRect(
          Rect.fromLTWH(b.x + box.x, b.y + box.y, box.width, box.height),
          lit ? selectedPinPaint : pinPaint,
        );
      }
      if (band == LodBand.overview) continue;
      _labelLayout(
        'frame:${frame.id}:${band.name}',
        frame.title,
        style,
        math.max(0, math.min(ConeFrameMetrics.titleMaxWidth, b.width - 8)),
      ).paint(
        canvas,
        Offset(
          b.x + ConeFrameMetrics.padding / 2,
          b.y + ConeFrameMetrics.padding / 2,
        ),
      );
      if (band != LodBand.detail) continue;
      for (final pin in frame.pins) {
        final box = node.ports[pin.id];
        if (box == null) continue;
        final name = _labelLayout(
          'framepin:${pin.id}:${band.name}',
          pin.name,
          style,
          BoundaryPortLabel.maxWidth,
        );
        final cy = b.y + box.y + box.height / 2 - name.height / 2;
        final west = pin.side != SchematicPortSide.east;
        name.paint(
          canvas,
          Offset(
            west
                ? b.x + ConeFrameMetrics.pinLabelGap
                : b.right - ConeFrameMetrics.pinLabelGap - name.width,
            cy,
          ),
        );
      }
    }
  }

  void _paintBoundaryPorts(Canvas canvas, LodBand band, Rect visibleRect) {
    final basePaint = Paint()
      ..color = _theme.colorScheme.tertiary
      ..style = PaintingStyle.fill;
    final selPaint = Paint()
      ..color = NetcruxColors.selectionAccent
      ..style = PaintingStyle.fill;
    final dimPaint = Paint()
      ..color = NetcruxColors.overlayDimStroke
      ..style = PaintingStyle.fill;
    final selectedBoundaryIds = _selectedBoundaryPortIds();
    final scene = SchematicSceneIndex.of(_laidOut);
    final ports = scene.boundaryPorts;
    final nodes = scene.boundaryPortNodes;
    final candidates = scene.boundaryPortsIn(visibleRect);
    final candidateCount = candidates?.length ?? ports.length;
    for (var k = 0; k < candidateCount; k++) {
      final i = candidates == null ? k : candidates[k];
      final port = ports[i];
      final pos = nodes[i];
      final rect = Rect.fromLTWH(
        pos.bounds.x,
        pos.bounds.y,
        pos.bounds.width,
        pos.bounds.height,
      );
      // Viewport cull: the visible rect carries a margin wide enough to
      // keep a just-off-screen port whose label reaches back into view.
      if (!visibleRect.overlaps(rect)) continue;
      final isHighlighted =
          _overlay.isEmpty || _overlay.highlightsBoundaryPort(port.id);
      final isSelected = selectedBoundaryIds.contains(port.id);
      // Filter-view hide mode: skip non-highlighted boundary ports
      // entirely when a [TraceOverlay] is active. Selection wins.
      if (_filterViewMode &&
          !_overlay.isEmpty &&
          !isHighlighted &&
          !isSelected) {
        continue;
      }
      final paint = isSelected
          ? selPaint
          : isHighlighted
          ? basePaint
          : dimPaint;
      canvas.drawRect(rect, paint);
      // A trace that climbs into the parent module through this port.
      if (_overlay.leavesAt(port.id)) {
        canvas.drawRect(
          rect.inflate(SchematicDetailMarks.leavingPortOutset),
          _leavingMarkPaint(),
        );
      }
      if (band == LodBand.detail && isHighlighted) {
        _paintBoundaryLabel(canvas, rect, port, band);
      }
    }
  }

  // ── Per-cell color override ─────────────────────────────────────

  /// Draws each cell [colors] names with a translucent fill and a stroked
  /// outline in its color, two marks so the color alone does not set the cell
  /// apart. A cell outside [visibleRect], or one the layout does not place in
  /// this scope, is skipped. O([colors]) per frame, not O(cells).
  void _paintCellColors(
    Canvas canvas,
    Map<String, Color> colors,
    Rect visibleRect,
  ) {
    final fill = Paint()..style = PaintingStyle.fill;
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    for (final entry in colors.entries) {
      final position = _laidOut.layout.findNode(entry.key);
      if (position == null) continue;
      final rect = Rect.fromLTWH(
        position.bounds.x,
        position.bounds.y,
        position.bounds.width,
        position.bounds.height,
      );
      if (!visibleRect.overlaps(rect)) continue;
      canvas
        ..drawRect(rect, fill..color = entry.value.withValues(alpha: 0.35))
        ..drawRect(rect.inflate(1.5), outline..color = entry.value);
    }
  }

  // ── Overlay files ───────────────────────────────────────────────

  /// The colour of a severity badge, and of a mark with a severity and no
  /// colour of its own: the colours an SVG export writes
  /// (`SvgExporter.overlaySeverityColor`), so the canvas and the file agree.
  static Color overlaySeverityColor(NetOverlaySeverity severity) =>
      switch (severity) {
        NetOverlaySeverity.error => const Color(0xffd62728),
        NetOverlaySeverity.warning => const Color(0xffff7f0e),
        NetOverlaySeverity.info => const Color(0xff1f77b4),
      };

  /// The stroke colour of [look], or null when it asks for no outline.
  static Color? _overlayStroke(NetOverlayLook look) {
    final color = look.color;
    if (color != null) return Color(color);
    final severity = look.severity;
    if (severity != null) return overlaySeverityColor(severity);
    return look.width != null ? const Color(0xff1f77b4) : null;
  }

  /// Draws the overlay files' [marks]: each marked wire in its colour and
  /// width (a selected wire keeps its selection paint), each marked cell and
  /// module port outlined 4 units outside its body (beyond the selection
  /// accent) and tinted by its fill, each marked pin as a dot; then, in the
  /// mid and detail bands, labels and severity badges. While a trace dims
  /// the rest, a mark on a dimmed element is drawn at 35% opacity.
  ///
  /// O(marks) for cells, pins and ports (each id resolved through the
  /// layout's index); the wire pass walks only the wires in view, and is
  /// skipped when no net is marked.
  void _paintOverlayMarks(
    Canvas canvas,
    NetOverlayScopeMarks marks,
    LodBand band,
    Rect visibleRect,
  ) {
    final dimming = !_overlay.isEmpty;
    Color faded(Color c, {required bool lit}) =>
        dimming && !lit ? c.withValues(alpha: c.a * 0.35) : c;
    final decorations = <(Rect, NetOverlayLook, bool)>[];
    if (marks.nets.isNotEmpty) {
      final selected = _selectedEdgeIds();
      final scene = SchematicSceneIndex.of(_laidOut);
      final wires = scene.wires;
      final candidates = scene.wiresIn(visibleRect);
      final candidateCount = candidates?.length ?? wires.length;
      // One label and badge per net, keyed on the net and not on its look:
      // a report flags many nets with one message, and each gets its badge
      // (the SVG export badges every marked net the same way).
      final labelled = <Object?>{};
      for (var k = 0; k < candidateCount; k++) {
        final i = candidates == null ? k : candidates[k];
        final edge = wires[i];
        // A wire of another module in a crossing cone is marked by the net
        // the drawing gave it (`crossingConeOverlayMarks`).
        final netId = _drawnNetIdOf(edge);
        final look = netId == null ? null : marks.nets[netId];
        if (look == null || edge.points.length < 2) continue;
        if (selected.contains(edge.id)) continue;
        if (!visibleRect.overlaps(scene.wireBounds(i))) continue;
        final lit = _overlay.highlightedEdgeIds.contains(edge.id);
        final color = _overlayStroke(look) ?? const Color(0xff1f77b4);
        final paint = Paint()
          ..color = faded(color, lit: lit)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _strokeWidth(
            band,
            overview: 1.8,
            other: look.width ?? 2.5,
          )
          ..strokeCap = StrokeCap.round;
        final path = Path()..moveTo(edge.points.first.x, edge.points.first.y);
        for (var p = 1; p < edge.points.length; p++) {
          path.lineTo(edge.points[p].x, edge.points[p].y);
        }
        canvas.drawPath(path, paint);
        if (labelled.add(netId)) {
          final a = edge.points[0];
          final b = edge.points[1];
          final mid = Offset((a.x + b.x) / 2, (a.y + b.y) / 2);
          decorations.add((
            Rect.fromCenter(center: mid, width: 0, height: 0),
            look,
            lit,
          ));
        }
      }
    }
    void outline(String id, NetOverlayLook look, {required bool lit}) {
      final position = _laidOut.layout.findNode(id);
      if (position == null) return;
      final body = Rect.fromLTWH(
        position.bounds.x,
        position.bounds.y,
        position.bounds.width,
        position.bounds.height,
      ).inflate(4);
      if (!visibleRect.overlaps(body)) return;
      final fill = look.fill;
      if (fill != null) {
        canvas.drawRect(body, Paint()..color = faded(Color(fill), lit: lit));
      }
      final stroke = _overlayStroke(look);
      if (stroke != null) {
        canvas.drawRect(
          body,
          Paint()
            ..color = faded(stroke, lit: lit)
            ..style = PaintingStyle.stroke
            ..strokeWidth = look.width ?? 2.5,
        );
      }
      decorations.add((body, look, lit));
    }

    for (final MapEntry(key: id, value: look) in marks.cells.entries) {
      outline(id, look, lit: _overlay.highlightedCellIds.contains(id));
    }
    for (final MapEntry(key: id, value: look) in marks.ports.entries) {
      outline(id, look, lit: _overlay.highlightedBoundaryPortIds.contains(id));
    }
    for (final MapEntry(key: id, value: look) in marks.pins.entries) {
      final separator = id.lastIndexOf(':');
      if (separator <= 0) continue;
      final cellId = id.substring(0, separator);
      final owner = _laidOut.layout.findNode(cellId);
      final box = owner?.ports[id];
      if (owner == null || box == null) continue;
      final center = Offset(
        owner.bounds.x + box.x + box.width / 2,
        owner.bounds.y + box.y + box.height / 2,
      );
      if (!visibleRect.contains(center)) continue;
      final lit = _overlay.highlightedCellIds.contains(cellId);
      final color = _overlayStroke(look) ?? const Color(0xff1f77b4);
      final radius = look.width ?? 3.5;
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = faded(color, lit: lit),
      );
      decorations.add((
        Rect.fromCircle(center: center, radius: radius),
        look,
        lit,
      ));
    }
    if (!AnnotationBadgeLayout.drawnIn(band)) return;
    final style = (_theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      color: _theme.colorScheme.onSurface,
    );
    final backing = Paint()
      ..color = _theme.colorScheme.surface.withValues(alpha: 0.85);
    for (final (rect, look, lit) in decorations) {
      final label = look.label;
      if (label != null) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 240);
        final origin = Offset(
          rect.right - painter.width,
          rect.top - painter.height - 2,
        );
        canvas.drawRect(
          (origin & painter.size).inflate(1.5),
          backing,
        );
        painter
          ..paint(canvas, origin)
          ..dispose();
      }
      final severity = look.severity;
      if (severity != null) {
        final c = rect.topRight;
        canvas
          ..drawCircle(
            c,
            5,
            Paint()..color = faded(overlaySeverityColor(severity), lit: lit),
          )
          ..drawCircle(
            c,
            5,
            Paint()
              ..color = _theme.colorScheme.surface
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5,
          );
      }
    }
  }

  // ── Crossing overlay (CDC + Reset) ──────────────────────────────

  /// Draws the active [SchematicCrossingOverlay]: first every laid-out
  /// wire of the crossing net ([SchematicCrossingOverlay.netIds], matched
  /// on [EdgeRoute.netId] the way a wire selection is, so each strand of
  /// a bus paints), then a severity-coded outline around each named cell.
  /// The wires take the severity colour at the selected-wire core width,
  /// so a crossing net that is also selected reads as the crossing.
  ///
  /// Source-side cells get the
  /// strongest stroke, intermediate cells get a medium stroke, and
  /// destination cells get the strongest stroke as well — the
  /// overlay's severity colour drives the hue, the role drives the
  /// stroke weight.
  ///
  /// The pass runs last — after the regular cell / edge / boundary
  /// painting, and therefore after the per-cell selection accent
  /// [_paintCells] strokes inline. On a cell that is both selected and
  /// part of the crossing, the severity outline is what the user sees;
  /// the two strokes are at different inflations so the accent stays
  /// partly visible underneath.
  ///
  /// The cell cost is O(overlay cells), not O(design cells): the three id
  /// sets are iterated directly and each id is resolved through
  /// [NetlistLayout.findNode]'s O(1) index. Scanning every cell in the
  /// graph and asking [SchematicCrossingOverlay.involvesCell] made an
  /// active overlay cost a full pass over the design on every frame,
  /// while a crossing names only a handful of cells. The wire pass walks
  /// only the wires the scene index puts in the viewport, and is skipped
  /// when the overlay names no nets.
  void _paintCrossingOverlay(
    Canvas canvas,
    SchematicCrossingOverlay overlay,
    LodBand band,
    Rect visibleRect,
  ) {
    final netIds = overlay.netIds;
    if (netIds.isNotEmpty) {
      final wirePaint = Paint()
        ..color = overlay.severityColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = _strokeWidth(
          band,
          overview: 1.8,
          other: 3.6,
          minDevicePx: 1.5,
        )
        ..strokeCap = StrokeCap.round;
      final scene = SchematicSceneIndex.of(_laidOut);
      final wires = scene.wires;
      final candidates = scene.wiresIn(visibleRect);
      final candidateCount = candidates?.length ?? wires.length;
      for (var k = 0; k < candidateCount; k++) {
        final i = candidates == null ? k : candidates[k];
        final edge = wires[i];
        final netId = edge.netId;
        if (netId == null || !netIds.contains(netId)) continue;
        if (edge.points.isEmpty) continue;
        if (!visibleRect.overlaps(scene.wireBounds(i))) continue;
        final path = Path()..moveTo(edge.points.first.x, edge.points.first.y);
        for (var p = 1; p < edge.points.length; p++) {
          path.lineTo(edge.points[p].x, edge.points[p].y);
        }
        canvas.drawPath(path, wirePaint);
      }
    }
    final sourcePaint = Paint()
      ..color = overlay.severityColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    final intermediatePaint = Paint()
      ..color = overlay.severityColor.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final destinationPaint = Paint()
      ..color = overlay.severityColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    // Role precedence matches the previous per-cell branch: source wins
    // over destination, destination over intermediate. Painting the sets
    // in that order and skipping ids already drawn keeps a cell that
    // appears in two roles stroked exactly once, as before.
    final painted = <String>{};
    void paintRole(Set<String> cellIds, Paint paint) {
      for (final cellId in cellIds) {
        if (!painted.add(cellId)) continue;
        final position = _laidOut.layout.findNode(cellId);
        if (position == null) continue;
        // 2dp inflation keeps the outline visually distinct from the
        // cell body without occluding pin stubs.
        canvas.drawRect(
          Rect.fromLTWH(
            position.bounds.x - 2,
            position.bounds.y - 2,
            position.bounds.width + 4,
            position.bounds.height + 4,
          ),
          paint,
        );
      }
    }

    paintRole(overlay.sourceCellIds, sourcePaint);
    paintRole(overlay.destinationCellIds, destinationPaint);
    paintRole(overlay.intermediateCellIds, intermediatePaint);
  }

  // ── Annotation badges ───────────────────────────────────────────

  /// Draws a note badge on every annotated element the layout places in
  /// view: a disc in the theme's secondary colour, ringed in the canvas
  /// background, carrying three short lines of text in the disc's
  /// on-colour. The radius comes from [AnnotationBadgeLayout.radiusAt], so
  /// the badge the click test finds is the badge drawn.
  ///
  /// O(markers) per frame: the layout resolves each element by id.
  void _paintAnnotationBadges(
    Canvas canvas,
    SchematicAnnotationMarkers markers,
    Rect visibleRect,
  ) {
    final zoom = _transform.zoom;
    final radius = AnnotationBadgeLayout.radiusAt(zoom);
    final colors = AnnotationBadgeColors.of(_theme);
    final fill = Paint()
      ..color = colors.fill
      ..style = PaintingStyle.fill;
    final ring = Paint()
      ..color = colors.ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.25;
    final glyph = Paint()
      ..color = colors.glyph
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.18
      ..strokeCap = StrokeCap.round;
    for (final badge in AnnotationBadgeLayout.place(_laidOut, markers)) {
      final c = badge.center;
      if (!visibleRect.contains(c)) continue;
      // Every note on the element resolved (netcrux#112): the same badge,
      // faded, so open threads are the ones that stand out.
      final faded = badge.marker.allResolved;
      if (faded) canvas.saveLayer(null, Paint()..color = _fadedBadge);
      canvas
        ..drawCircle(c, radius, fill)
        ..drawCircle(c, radius, ring);
      final half = radius * 0.45;
      final step = radius * 0.36;
      canvas
        ..drawLine(c.translate(-half, -step), c.translate(half, -step), glyph)
        ..drawLine(c.translate(-half, 0), c.translate(half, 0), glyph)
        ..drawLine(
          c.translate(-half, step),
          c.translate(half * 0.3, step),
          glyph,
        );
      if (faded) canvas.restore();
    }
  }

  /// The layer paint of a badge whose notes are all resolved: 60 % opacity.
  static const Color _fadedBadge = Color(0x99000000);

  // ── Collaboration presence ──────────────────────────────────────

  /// Draws the other participants' selections and pointers.
  ///
  /// Two passes with different scaling rules, and the split is the whole
  /// design of this method:
  ///
  /// * **Selections are design-space geometry.** A colleague's outline has
  ///   to sit exactly on the cell or wire they picked, so it is stroked in
  ///   the same transformed space everything else uses. Stroke widths are
  ///   divided by the zoom so the outline stays a consistent *visual*
  ///   weight — an outline that thickens as you zoom in swallows the shape
  ///   it is outlining.
  /// * **Pointers are chrome.** A cursor glyph and a name label are read at
  ///   screen size, not design size, so each one counter-scales by `1/zoom`
  ///   around its anchor. Without that, zooming out to see a whole design
  ///   shrinks every colleague's cursor to nothing at precisely the moment
  ///   the room is most likely to be pointing at something.
  ///
  /// Cost is O(remote selections + participants), never O(design): every id
  /// resolves through [NetlistLayout.findNode] / [NetlistLayout.findEdge],
  /// which are O(1) memoized indexes. A room of eight people who have each
  /// selected a handful of elements is a few dozen lookups per frame.
  void _paintPresenceOverlay(Canvas canvas, CollabPresenceOverlay presence) {
    final zoom = _transform.zoom;
    // Guard the divisions below. `zoom` is clamped well above zero by the
    // gesture handler, but this runs on whatever the render object was last
    // handed, and a zero would produce infinities inside Skia rather than an
    // exception anything catches.
    final inverseZoom = zoom > 0 ? 1.0 / zoom : 1.0;

    _paintPresenterTrace(canvas, presence, inverseZoom);
    _paintPresenceSelections(canvas, presence, inverseZoom);
    for (final cursor in presence.cursors) {
      _paintPresenceCursor(canvas, cursor, inverseZoom);
    }
  }

  /// Draws the presenter's trace overlay as a translucent glow in their
  /// colour, beneath the selection outlines.
  ///
  /// A glow rather than the local overlay's dimming: dimming is how *this*
  /// user's own trace reads, and it must stay theirs. The presenter's trace is
  /// what somebody else is showing, laid over the schematic without changing
  /// what the local overlay lights or dims.
  void _paintPresenterTrace(
    Canvas canvas,
    CollabPresenceOverlay presence,
    double inverseZoom,
  ) {
    final color = presence.presenterTraceColor;
    if (presence.presenterTraceIds.isEmpty || color == null) return;
    final glow = Paint()
      ..color = color.withValues(alpha: 0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0 * inverseZoom
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final id in presence.presenterTraceIds) {
      final node = _laidOut.layout.findNode(id);
      if (node != null) {
        canvas.drawRect(
          Rect.fromLTWH(
            node.bounds.x,
            node.bounds.y,
            node.bounds.width,
            node.bounds.height,
          ).inflate(2.0 * inverseZoom),
          glow,
        );
        continue;
      }
      final edge = _laidOut.layout.findEdge(id);
      if (edge != null && edge.points.length >= 2) {
        final path = Path()..moveTo(edge.points.first.x, edge.points.first.y);
        for (var i = 1; i < edge.points.length; i++) {
          path.lineTo(edge.points[i].x, edge.points[i].y);
        }
        canvas.drawPath(path, glow);
      }
      // An id this layout does not have is dropped: a presenter on another
      // elaboration names elements that are not here, which the netlist
      // mismatch banner reports.
    }
  }

  /// Outlines every element a remote participant has selected, in their
  /// colour.
  void _paintPresenceSelections(
    Canvas canvas,
    CollabPresenceOverlay presence,
    double inverseZoom,
  ) {
    if (presence.selectionColors.isEmpty) return;
    // Dashes rather than a solid stroke: a remote selection must not read as
    // your own. The local accent is a solid amber outline plus a filled tint
    // (see [_paintCellSelectionOverlay]); a dashed outline in a palette
    // colour is distinguishable from it at a glance and at any zoom, which a
    // second solid outline in a different hue is not.
    for (final entry in presence.selectionColors.entries) {
      final paint = Paint()
        ..color = entry.value
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0 * inverseZoom
        ..strokeCap = StrokeCap.round;

      final node = _laidOut.layout.findNode(entry.key);
      if (node != null) {
        final inset = 3.0 * inverseZoom;
        _strokeDashedRect(
          canvas,
          Rect.fromLTWH(
            node.bounds.x - inset,
            node.bounds.y - inset,
            node.bounds.width + inset * 2,
            node.bounds.height + inset * 2,
          ),
          paint,
          inverseZoom,
        );
        continue;
      }

      final edge = _laidOut.layout.findEdge(entry.key);
      if (edge != null && edge.points.length >= 2) {
        final path = Path()..moveTo(edge.points.first.x, edge.points.first.y);
        for (var i = 1; i < edge.points.length; i++) {
          path.lineTo(edge.points[i].x, edge.points[i].y);
        }
        canvas.drawPath(path, paint..strokeWidth = 3.0 * inverseZoom);
        continue;
      }

      // Ports arrive as `cellId:portId`; resolve the cell and then the port
      // box within it. An id that resolves to nothing is dropped silently —
      // a peer on a different elaboration of the design will name elements
      // this layout does not have, and that is a mismatch the netlist-hash
      // banner reports, not something to draw a stray box for.
      final separator = entry.key.lastIndexOf(':');
      if (separator <= 0) continue;
      final owner = _laidOut.layout.findNode(
        entry.key.substring(0, separator),
      );
      final box = owner?.ports[entry.key];
      if (owner == null || box == null) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          owner.bounds.x + box.x,
          owner.bounds.y + box.y,
          box.width,
          box.height,
        ).inflate(2.0 * inverseZoom),
        paint,
      );
    }
  }

  /// Strokes [rect] as a dashed outline.
  ///
  /// Flutter has no dash support on [Paint], and pulling `path_drawing` in
  /// for four straight lines would be a dependency for an afternoon's
  /// arithmetic. Dash length is in *design* units scaled by [inverseZoom],
  /// so the dashes stay the same visual size at every zoom.
  void _strokeDashedRect(
    Canvas canvas,
    Rect rect,
    Paint paint,
    double inverseZoom,
  ) {
    final dash = 6.0 * inverseZoom;
    final gap = 4.0 * inverseZoom;
    void dashedLine(Offset from, Offset to) {
      final delta = to - from;
      final length = delta.distance;
      if (length <= 0) return;
      final step = delta / length;
      var travelled = 0.0;
      while (travelled < length) {
        final end = (travelled + dash).clamp(0.0, length);
        canvas.drawLine(
          from + step * travelled,
          from + step * end,
          paint,
        );
        travelled = end + gap;
      }
    }

    dashedLine(rect.topLeft, rect.topRight);
    dashedLine(rect.topRight, rect.bottomRight);
    dashedLine(rect.bottomRight, rect.bottomLeft);
    dashedLine(rect.bottomLeft, rect.topLeft);
  }

  /// Draws one remote pointer: an arrow glyph with the participant's name on
  /// a filled chip beside it, both at screen size.
  void _paintPresenceCursor(
    Canvas canvas,
    CollabPresenceCursor cursor,
    double inverseZoom,
  ) {
    canvas
      ..save()
      ..translate(cursor.x, cursor.y)
      // Everything below this line is in screen units: the counter-scale
      // cancels the viewport zoom, so a 14 px label is 14 px whatever the
      // design is scaled to.
      ..scale(inverseZoom, inverseZoom);

    final fill = Paint()..color = cursor.color;
    // A plain triangular pointer. Deliberately not the platform cursor
    // shape: it must read as somebody else's, and matching the local
    // pointer exactly is how you get two cursors nobody can tell apart.
    final arrow = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 15)
      ..lineTo(4.2, 11.2)
      ..lineTo(6.8, 17)
      ..lineTo(9.4, 15.8)
      ..lineTo(6.8, 10.2)
      ..lineTo(12, 9.6)
      ..close();
    // A thin dark outline so a light palette colour still has an edge
    // against a light canvas.
    final outline = Paint()
      ..color = const Color(0x99000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas
      ..drawPath(arrow, fill)
      ..drawPath(arrow, outline);
    if (cursor.isPresenter) {
      // The presenter's pointer is ringed, so the room can tell at a glance
      // whose pointer is driving.
      canvas.drawCircle(
        Offset.zero,
        9,
        Paint()
          ..color = cursor.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    final label = TextPainter(
      text: TextSpan(
        text: cursor.label,
        style: const TextStyle(
          color: Color(0xFF101010),
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 160);

    const chipPadH = 5.0;
    const chipPadV = 3.0;
    final chip = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        14,
        14,
        label.width + chipPadH * 2,
        label.height + chipPadV * 2,
      ),
      const Radius.circular(3),
    );
    canvas.drawRRect(chip, fill);
    // Dark text on the participant's own colour, rather than the theme's
    // onSurface: the chip is filled with an arbitrary palette hue, so the
    // contrast has to be decided against that hue and not against the
    // canvas behind it.
    label
      ..paint(canvas, const Offset(14 + chipPadH, 14 + chipPadV))
      ..dispose();

    canvas.restore();
  }

  void _paintBoundaryLabel(
    Canvas canvas,
    Rect rect,
    SchematicBoundaryPort port,
    LodBand band,
  ) {
    final style = (_theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      color: _theme.colorScheme.onSurface,
    );
    final painter = _labelLayout(
      'b:${port.id}:${band.name}',
      port.name,
      style,
      BoundaryPortLabel.maxWidth,
    );
    // The label goes on the side the port's wire does not use, where the
    // layout left room for it (see [BoundaryPortLabel.onWest]). On the wire
    // side the name was drawn over its own wire.
    final origin = Offset(
      BoundaryPortLabel.onWestIn(_laidOut.graph, port)
          ? rect.left - SchematicDetailMarks.boundaryLabelGap - painter.width
          : rect.right + SchematicDetailMarks.boundaryLabelGap,
      rect.center.dy - painter.height / 2,
    );
    painter.paint(canvas, origin);
  }
}

/// The overview band's wire batches, one per paint: filled while the wires
/// are walked, each stroked once after the walk.
/// [path] as dashes of [kFanoutWireDash] separated by gaps of
/// [kFanoutWireGap], in layout units, along its whole length: the dashes
/// the SVG export draws (`stroke-dasharray`).
@visibleForTesting
Path dashedPath(Path path) {
  final dashed = Path();
  for (final metric in path.computeMetrics()) {
    var distance = 0.0;
    while (distance < metric.length) {
      final end = math.min(distance + kFanoutWireDash, metric.length);
      dashed.addPath(metric.extractPath(distance, end), Offset.zero);
      distance = end + kFanoutWireGap;
    }
  }
  return dashed;
}

class _OverviewWireBatches {
  _OverviewWireBatches({required int capacity, required bool withActivity})
    : base = OverviewLineBatch(capacity),
      activity = withActivity ? <Color, OverviewLineBatch>{} : null;

  /// Wires in the default (or, under activity colouring, the uncoloured)
  /// paint: most of them, so sized for the candidates.
  final OverviewLineBatch base;

  /// Wires an active overlay dims.
  final OverviewLineBatch dim = OverviewLineBatch();

  /// Wires an active overlay highlights, in the cone accent.
  final OverviewLineBatch cone = OverviewLineBatch();

  /// Selected wires, stroked last as glow then core.
  final OverviewLineBatch selected = OverviewLineBatch();

  /// Activity-coloured wires, one batch per colour; `null` when no activity
  /// colouring is shown.
  final Map<Color, OverviewLineBatch>? activity;
}

/// Hard limits applied to viewport zoom.
class SchematicViewportLimits {
  /// Hard floor on zoom. Low enough that the largest flat scope the native
  /// layout engine hands back, a hundred thousand cells at ~470 000 ×
  /// 280 000 px, still fits a normal window. Each earlier floor clamped the
  /// fit of the next size up (0.1 clamped picorv32's core at ~15 000 ×
  /// 43 000 px; 0.01 clamped the hundred-thousand-cell fixture), and a
  /// clamped fit centres the camera on empty space between packed
  /// components with every cell sub-pixel, which reads as a blank pane. What
  /// keeps a fit this far out legible is [overviewMinCellPx] and
  /// [overviewMinWirePx], not the number itself.
  static const double minZoom = 0.001;

  /// Smallest footprint, in device pixels, the overview band gives a cell.
  ///
  /// At the zoom a hundred-thousand-cell scope fits, about 0.003, a 52 px
  /// cell is a sixth of a pixel and a whole scope vanished while the scroll
  /// bars insisted it was there. Two pixels keeps every cell a visible
  /// speck, so the scope reads as a fabric with its density and its
  /// component packing intact.
  static const double overviewMinCellPx = 2;

  /// The same floor for wires in the overview band: one device pixel.
  static const double overviewMinWirePx = 1;

  /// Hard ceiling on zoom (1000%).
  static const double maxZoom = 10;

  /// Clamps [zoom] to `[minZoom, maxZoom]`.
  static double clampZoom(double zoom) {
    if (zoom < minZoom) return minZoom;
    if (zoom > maxZoom) return maxZoom;
    return zoom;
  }
}

/// Drop-on-the-floor sink used by tests that don't care about stats.
class NoopRenderStatsSink implements RenderStatsSink {
  /// Creates a no-op sink.
  const NoopRenderStatsSink();

  @override
  void record(PaneRenderStats stats) {}
}

/// Recording sink so tests can introspect what the painter emitted.
class RecordingRenderStatsSink implements RenderStatsSink {
  /// Creates a recording sink with no samples.
  RecordingRenderStatsSink();

  /// Every sample recorded, in order.
  final List<PaneRenderStats> samples = <PaneRenderStats>[];

  /// Convenience: the most recent sample, or `null` before any
  /// paint has happened.
  PaneRenderStats? get last => samples.isEmpty ? null : samples.last;

  @override
  void record(PaneRenderStats stats) => samples.add(stats);
}

/// A custom-symbol cell whose label [SchematicCanvasRenderObject] paints
/// outside its drawing after the wires: the cell, its node rectangle in
/// design units, and whether the active overlay highlights it.
class _OutsideLabel {
  const _OutsideLabel(this.cell, this.rect, {required this.isHighlighted});

  final SchematicCell cell;
  final Rect rect;
  final bool isHighlighted;
}
