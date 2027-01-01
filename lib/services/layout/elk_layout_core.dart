// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Flutter-free half of the layout pipeline: the solver interfaces, the
// layout exceptions and progress, and the ELK input builder. The headless
// `netcrux render` command lays scopes out with these and the native solver
// alone; `elk_layout_service.dart` re-exports them for the app.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/port_anchor.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/schematic/boundary_port_label.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/schematic/symbol_shapes.dart';
import 'package:netcrux/services/layout/fanout_summary_plan.dart';
import 'package:netcrux/services/layout/selector_bank.dart';
import 'package:netcrux/services/schematic/net_edge_enumeration.dart';
import 'package:netcrux/services/schematic/work_steps.dart';

/// One layout engine behind the worker: ELK JSON in, laid-out ELK JSON out.
///
/// The desktop engine is `NativeElkSolver`, the vendored elkrs port through
/// `native/elk_ffi`; tests inject their own through
/// [ElkLayoutService.new]'s `solverFactory`. The service, the caches and the
/// renderer never learn which one answered.
abstract class ElkSolver {
  /// Lays out [inputJson] and returns the result document. Throws
  /// [LayoutException] when the engine rejects the input.
  String solve(String inputJson);

  /// A short name for the stderr announcement and diagnostics, such as
  /// `native (elkrs 0.1.1)`.
  String get engineDescription;

  /// Releases the engine. Subsequent calls are no-ops.
  void dispose();
}

/// Thrown by [ElkLayoutService] when the layout pipeline fails: the layout
/// engine cannot be loaded ([LayoutFailureKind.engineUnavailable]), or it
/// rejected the input, or its result could not be read. Carries a short
/// message for the error view's details and retains the underlying cause
/// for diagnostics.
class LayoutException implements Exception {
  /// Creates a layout exception.
  const LayoutException(
    this.message, {
    this.cause,
    this.kind = LayoutFailureKind.other,
    this.engineFile,
  });

  /// One-line message, shown under the error view's Details.
  final String message;

  /// Underlying error (if any): a `dlopen` failure, a parse error.
  final Object? cause;

  /// What went wrong, as far as the canvas words it differently.
  final LayoutFailureKind kind;

  /// For [LayoutFailureKind.engineUnavailable], the file that failed to
  /// load: the native library's file name on desktop (`libelk_ffi.dylib`,
  /// `libelk_ffi.so`, `elk_ffi.dll`), or the worker script or module path
  /// on web (`wasm/elk_wasm_worker.js`, `wasm/elk_wasm.js`,
  /// `wasm/elk_wasm_bg.wasm`). `null` for every other kind.
  final String? engineFile;

  @override
  String toString() => cause == null
      ? 'LayoutException: $message'
      : 'LayoutException: $message (cause: $cause)';
}

/// The kinds of layout failure the schematic canvas words differently.
enum LayoutFailureKind {
  /// Anything not singled out below; the engine's own text is the detail.
  other,

  /// The layout engine could not be loaded: the native library on desktop,
  /// or the worker script or WebAssembly module on web. Nothing can be laid
  /// out until the file is restored, and there is no other engine to switch
  /// to; [LayoutException.engineFile] names the file.
  engineUnavailable,
}

/// [failure] as a message that can cross an isolate boundary, for
/// [layoutExceptionFromMessage] on the other side.
Map<String, Object?> layoutExceptionToMessage(LayoutException failure) =>
    <String, Object?>{
      'ok': false,
      'error': failure.message,
      'kind': failure.kind.name,
      'engineFile': failure.engineFile,
    };

/// The [LayoutException] a worker sent as [message] (see
/// [layoutExceptionToMessage]). A message without a kind is an error that
/// was not a [LayoutException] on the worker: its text is prefixed with
/// [prefix] and its kind is [LayoutFailureKind.other], as is a kind this
/// build does not know.
LayoutException layoutExceptionFromMessage(
  Map<Object?, Object?> message, {
  String prefix = 'elk layout failed: ',
}) {
  final kind = message['kind'];
  if (kind == null) return LayoutException('$prefix${message['error']}');
  final engineFile = message['engineFile'];
  return LayoutException(
    '${message['error']}',
    kind: LayoutFailureKind.values.firstWhere(
      (k) => k.name == kind,
      orElse: () => LayoutFailureKind.other,
    ),
    engineFile: engineFile is String ? engineFile : null,
  );
}

/// Thrown by [ElkLayoutService.layout] when the solve was abandoned through
/// [ElkLayoutService.cancelInFlightLayout]: the user stopped it, or moved on
/// to another scope or view. Not a failure; nothing went wrong with the
/// input.
class LayoutCancelledException extends LayoutException {
  /// Creates the cancel signal.
  const LayoutCancelledException() : super('layout canceled');
}

/// The ELK Layered phase a running layout is in, in the order they run.
enum LayoutPhase {
  /// Reversing a few edges so that every cycle can be drawn one way.
  cycleBreaking,

  /// Assigning each node to a layer (a column, for a left-to-right
  /// schematic).
  layering,

  /// Ordering the nodes in each layer so fewer edges cross; usually the
  /// longest phase.
  crossingMinimization,

  /// Giving every node its final coordinates.
  nodePlacement,

  /// Routing the edges between the placed nodes.
  edgeRouting;

  /// The phase for an `elk_ffi` / `elk_wasm` progress code (1 to 5), or
  /// `null` for 0 (no report yet) or a code this build does not know.
  static LayoutPhase? fromCode(int code) =>
      code >= 1 && code <= values.length ? values[code - 1] : null;

  /// The phase for an elkrs phase name (`Phase::name`, e.g. `"node
  /// placement"`), or `null` for a name this build does not know.
  static LayoutPhase? fromName(String name) => switch (name) {
    'cycle breaking' => cycleBreaking,
    'layering' => layering,
    'crossing minimization' => crossingMinimization,
    'node placement' => nodePlacement,
    'edge routing' => edgeRouting,
    _ => null,
  };
}

/// How far a running layout has got, as the engine reports it.
@immutable
class LayoutProgress {
  /// Creates a progress report.
  const LayoutProgress({required this.phase, this.fraction});

  /// The phase about to run or running.
  final LayoutPhase phase;

  /// The share of the layout done, in [0, 1), or `null` when the engine
  /// does not know it.
  final double? fraction;

  @override
  bool operator ==(Object other) =>
      other is LayoutProgress &&
      other.phase == phase &&
      other.fraction == fraction;

  @override
  int get hashCode => Object.hash(phase, fraction);

  @override
  String toString() => 'LayoutProgress(${phase.name}, $fraction)';
}

/// The progress to publish after [current] when the engine reports [next]:
/// one that never goes backwards. The engine can run a phase again for a
/// nested part of the design, which would show "Placing cells", then
/// "Reducing wire crossings", then "Placing cells" again; the user sees the
/// furthest phase reached, and the share done only grows.
LayoutProgress monotonicLayoutProgress(
  LayoutProgress? current,
  LayoutProgress next,
) {
  if (current == null) return next;
  if (next.phase.index < current.phase.index) return current;
  final before = current.fraction;
  final after = next.fraction;
  if (before == null || after == null || after >= before) return next;
  return LayoutProgress(phase: next.phase, fraction: before);
}

/// A solve running off the calling thread, started by [ElkJobSolver.start]:
/// the caller polls it, may cancel it, and collects the result with
/// [finish].
abstract class ElkSolveJob {
  /// Whether the result is ready, and the latest progress (`null` before
  /// the engine's first report).
  ({bool done, LayoutProgress? progress}) poll();

  /// Asks the engine to stop at its next check. [finish] then throws
  /// [LayoutCancelledException]. A no-op once the job is done.
  void cancel();

  /// The laid-out document, once [poll] has reported the job done. Throws
  /// [LayoutCancelledException] for a cancelled job and [LayoutException]
  /// when the engine rejected the input. Releases the job.
  String finish();
}

/// An [ElkSolver] that can also run a solve in the background, with
/// progress reports and a cooperative cancel: the native engine. A solver
/// that cannot (a test's) has its worker killed to cancel it.
abstract class ElkJobSolver implements ElkSolver {
  /// Starts laying out [inputJson] and returns at once.
  ElkSolveJob start(String inputJson);
}

/// Polls [job] until it is done, passing each new progress report to
/// [onProgress], and returns its result (see [ElkSolveJob.finish]).
///
/// The poll interval starts at a millisecond and doubles up to
/// [maxInterval], so the result is collected within [maxInterval] of the
/// engine finishing (a poll is an FFI call that reads two atomics, so
/// polling often costs nothing a user could measure, while a coarse
/// interval would add its own length to every layout).
Future<String> driveElkSolveJob(
  ElkSolveJob job, {
  void Function(LayoutProgress progress)? onProgress,
  Duration maxInterval = const Duration(milliseconds: 8),
}) async {
  var interval = const Duration(milliseconds: 1);
  LayoutProgress? last;
  while (true) {
    final (:done, :progress) = job.poll();
    if (progress != null && progress != last) {
      last = progress;
      onProgress?.call(progress);
    }
    if (done) return job.finish();
    await Future<void>.delayed(interval);
    if (interval < maxInterval) {
      interval *= 2;
      if (interval > maxInterval) interval = maxInterval;
    }
  }
}

/// Pluggable persistent store for solved layouts, keyed by a stable content
/// hash of the ELK input, so a re-opened design skips the solve.
/// Implemented per-platform: `dart:io` files on desktop, none on web (a
/// browser has no file system to persist to). The value is the raw engine
/// result JSON string. All methods are best-effort: `read`
/// returns null on miss/error, `write` silently drops on error.
abstract interface class LayoutDiskCache {
  /// Returns the cached layout-result JSON for [key], or null on miss.
  Future<String?> read(String key);

  /// Stores [value] (the layout-result JSON) under [key].
  Future<void> write(String key, String value);
}

/// The most edges a net may have and still be routed by the layout; a net
/// with more is drawn as an implied global net (clock, reset, enables).
const int highFanoutEdgeCap = 32;

/// The part of a scope a cone view lays out: the cells, boundary ports and
/// wires [buildElkInput] keeps, by the ids the whole scope gives them.
@immutable
class ElkSubgraph {
  /// Creates a sub-graph selection.
  const ElkSubgraph({
    required this.cellIds,
    required this.boundaryPortIds,
    required this.edgeIds,
  });

  /// The cells kept, by cell name.
  final Set<String> cellIds;

  /// The boundary ports kept, by `port:<name>` id.
  final Set<String> boundaryPortIds;

  /// The wires kept, by `netEdgeId` id.
  final Set<String> edgeIds;
}

/// Builds the ELK-compatible input JSON for a single module out of a
/// [NetlistModel]. Pure function — exposed at the top level so it can be
/// unit-tested without spinning up a JS runtime.
///
/// Each Yosys [Cell] becomes one ELK node; each module [Port] also
/// becomes a node sitting on the boundary. Each Yosys [Net] (or each
/// connection between a cell port and another cell port / module port)
/// becomes one ELK edge. Bit-level granularity is collapsed to net-level
/// — no bit-fanout / bit-merge cells are drawn.
///
/// A cell whose `type` has an entry in [symbols] is drawn with a custom
/// symbol, and its node takes that symbol's shape instead of the built-in
/// one (see [symbolCellNodeSize] and [symbolPortCentres]). With no
/// [symbols] the input is exactly what it was before symbols existed.
///
/// A cell whose `type` has an entry in [liberty] with power or ground pins
/// (and no custom symbol) puts its power pins on the top face and its ground
/// pins on the bottom, so a gate symbol's inputs and output keep the left
/// and right faces to themselves, and its node is as tall as those pins
/// need. Every other cell's node is unchanged by [liberty].
///
/// With [only], the input holds just that part of the scope: the cells,
/// boundary ports and wires it names, each built exactly as for the whole
/// scope and under the same id. A net too wide to route in the whole scope
/// stays unrouted in the part, so a cone view draws a global net the way
/// the whole scope does. With no [only] the input is the whole scope's,
/// byte for byte, so the cached layouts of whole scopes keep their keys.
///
/// A bank of cells that feeds one `$pmux` select input (a wide `case`
/// statement's comparators, see [findSelectorBanks]) is one node in this
/// input, with one wire out to the select input and, when the cells' inputs
/// have a driver in the layout, one wire in from it
/// ([attachSelectorBankInputs]); lay out with [buildElkLayoutInput] and pass the
/// result through [expandSelectorBanks] to place the bank's cells.
///
/// With [fanout] enabled, a net with more sinks than its limit routes its
/// first sinks in natural name order and gathers the rest into summary
/// boxes, one stack node and one wire per net (`fanout_summary_plan.dart`);
/// [expandFanoutStacks] places the boxes. A cone view ([only]) decides which
/// nets are too wide on the whole scope, as before, and plans the cone's
/// wires of each. With [fanout] off (the default) such a net is left
/// unrouted whole and the input is what it was before boxes existed.
Map<String, Object?> buildElkInput(
  Module module, {
  CellSymbolGeometries symbols = CellSymbolGeometries.none,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  ElkSubgraph? only,
  FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
}) => buildElkLayoutParts(
  module,
  symbols: symbols,
  liberty: liberty,
  only: only,
  fanout: fanout,
).input;

/// [buildElkInput]'s input with summary boxes off, and the selector banks
/// folded into it, which [expandSelectorBanks] needs to turn the engine's
/// result into the layout of every cell.
///
/// With [foldSelectorBanks] false no bank is folded and the banks list is
/// empty: the part of one scope a cone that crosses module boundaries lays
/// out (`buildElkConeLayoutInput`), whose ids are renamed after the build.
({Map<String, Object?> input, List<SelectorBank> banks}) buildElkLayoutInput(
  Module module, {
  CellSymbolGeometries symbols = CellSymbolGeometries.none,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  ElkSubgraph? only,
  bool foldSelectorBanks = true,
}) {
  final (:input, :banks, fanouts: _) = buildElkLayoutParts(
    module,
    symbols: symbols,
    liberty: liberty,
    only: only,
    foldSelectorBanks: foldSelectorBanks,
  );
  return (input: input, banks: banks);
}

/// [buildElkInput]'s input, with the selector banks and the summary-box
/// stacks folded into it, which [expandSelectorBanks] and
/// [expandFanoutStacks] need to turn the engine's result into the layout of
/// every cell and box. [foldSelectorBanks] as for [buildElkLayoutInput].
ElkLayoutParts buildElkLayoutParts(
  Module module, {
  CellSymbolGeometries symbols = CellSymbolGeometries.none,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  ElkSubgraph? only,
  FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
  bool foldSelectorBanks = true,
}) {
  final result = WorkStepResult<ElkLayoutParts>();
  drainWorkSteps(
    buildElkLayoutPartsSteps(
      module,
      result,
      symbols: symbols,
      liberty: liberty,
      only: only,
      fanout: fanout,
      foldSelectorBanks: foldSelectorBanks,
    ),
  );
  return result.value;
}

/// What [buildElkLayoutParts] returns: the input, its selector banks and its
/// summary-box stacks.
typedef ElkLayoutParts = ({
  Map<String, Object?> input,
  List<SelectorBank> banks,
  List<FanoutStack> fanouts,
});

/// [buildElkLayoutParts] as a step generator: the same parts, byte for byte,
/// left in [result] by the last step. Each step handles about
/// [kWorkStepItems] cells, ports, nets or wires, so a caller that runs the
/// steps with the event loop free between them (`ElkLayoutPrep.sliced`, on
/// the web, which has no isolate to build the input on) never blocks it for
/// the whole scope; [drainWorkSteps] runs them in one piece, which is all
/// [buildElkLayoutParts] does.
///
/// The scope's net-edge enumeration is the one remembered for [module]'s
/// identity ([enumerateWholeModuleNetEdgesSteps]): the schematic graph of the
/// scope has already made it, so a layout input or a cone view's input
/// ([only]) of the same scope walks none of the scope's cells for it.
Iterable<void> buildElkLayoutPartsSteps(
  Module module,
  WorkStepResult<ElkLayoutParts> result, {
  CellSymbolGeometries symbols = CellSymbolGeometries.none,
  LibertyCellSymbols liberty = LibertyCellSymbols.none,
  ElkSubgraph? only,
  FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
  bool foldSelectorBanks = true,
}) sync* {
  ElkLayoutWorkCounts.inputBuilds++;
  final children = <Map<String, Object?>>[];
  final edges = <Map<String, Object?>>[];
  var cellCount = 0;
  // Items handled since the last step ended.
  var handled = 0;
  bool stepDue() {
    if (++handled < kWorkStepItems) return false;
    handled = 0;
    return true;
  }

  final enumerated = WorkStepResult<List<NetEdges>>();
  yield* enumerateWholeModuleNetEdgesSteps(module, enumerated);
  final netEdges = enumerated.value;
  yield null;

  // Module ports become nodes on the boundary so ELK can route edges to
  // them as endpoints. Each carries its name as a sized label outside the
  // box, on the side its wire does not use (see [BoundaryPortLabel]), so
  // ELK leaves room for the name: a neighbouring port or cell is never placed
  // over it, and the name never lies over the port's own wire.
  final drivingPorts = <String>{};
  for (final group in netEdges) {
    for (final edge in group.edges) {
      if (edge.sourcePortId.startsWith('port:')) {
        drivingPorts.add(edge.sourcePortId);
      }
    }
    if (stepDue()) yield null;
  }
  for (final entry in module.ports.entries) {
    if (stepDue()) yield null;
    final port = entry.value;
    final id = 'port:${port.name}';
    if (only != null && !only.boundaryPortIds.contains(id)) continue;
    final west = BoundaryPortLabel.onWest(
      direction: port.direction,
      drivesWire: drivingPorts.contains(id),
    );
    children.add(<String, Object?>{
      'id': id,
      'width': 16,
      'height': 16,
      // Whole numbers, written as integers: a double prints as `21.0` on
      // desktop and `21` in the browser, and the input must be the same text
      // on both (its hash keys the layout caches and the parity references).
      'labels': <Map<String, Object?>>[
        <String, Object?>{
          'text': port.name,
          'width': BoundaryPortLabel.widthFor(port.name).ceil(),
          'height': BoundaryPortLabel.height.ceil(),
        },
      ],
      'layoutOptions': <String, Object?>{
        'elk.nodeLabels.placement': west
            ? '[OUTSIDE, H_LEFT, V_CENTER]'
            : '[OUTSIDE, H_RIGHT, V_CENTER]',
        'elk.spacing.labelNode':
            '${SchematicDetailMarks.boundaryLabelGap.ceil()}',
      },
    });
  }

  // Cells become inner nodes. Each cell's connections list expands into
  // ELK ports beneath the node.
  //
  // Every cell fixes its port sides (`FIXED_SIDE`): inputs on the west
  // face, outputs on the east. Left FREE, ELK places a port wherever its
  // edges pull it, so a feedback edge or an unconnected pin could put both
  // pins of a LUT on one face. The order of ports along a face stays
  // ELK's choice, which keeps crossings low. Both engines read these as
  // `layoutOptions`; an element carries no `properties` map beside them,
  // because the importer reads only one of the two.
  for (final entry in module.cells.entries) {
    if (stepDue()) yield null;
    final cell = entry.value;
    if (only != null && !only.cellIds.contains(cell.name)) continue;
    cellCount++;
    // A cell drawn with a custom symbol gets a node of the drawing's shape
    // with its pins at the anchors; every other cell keeps the built-in
    // geometry below, byte for byte.
    final geometry = symbols[cell.type];
    if (geometry != null) {
      children.add(_symbolCellNode(cell, geometry));
      continue;
    }
    final library = liberty[cell.type];
    final supply = library != null && library.hasSupplyPins ? library : null;
    // Pins on the left and right faces, which set the node's height.
    var sidePins = 0;
    final ports = <Map<String, Object?>>[];
    for (final portName in cell.connections.keys) {
      final face = supply?.supplyFace(portName);
      if (face == null) sidePins++;
      ports.add(<String, Object?>{
        'id': '${cell.name}:$portName',
        'width': 4,
        'height': 4,
        'layoutOptions': <String, Object?>{
          'elk.port.side':
              face ?? elkPortSideFor(cell.portDirections[portName]),
        },
      });
    }
    children.add(<String, Object?>{
      'id': cell.name,
      'width': 80,
      'height': 32 + (sidePins * 10),
      'labels': <Map<String, Object?>>[
        <String, Object?>{'text': '${cell.name}\\n(${cell.type})'},
      ],
      'ports': ports,
      'layoutOptions': const <String, Object?>{
        'elk.portConstraints': 'FIXED_SIDE',
      },
    });
  }

  // Route only "datapath" nets as point-to-point edges, skipping
  // high-fanout global nets (clock, reset, enable — which drive every
  // flop). A net with more than [highFanoutEdgeCap] edges is treated as
  // global and left un-routed in the layout; with summary boxes on, its
  // first sinks are routed and the rest drawn as boxes (below).
  //
  // Why: a single high-fanout net (clk → ~1 600 flops) expands to ~1 600
  // point-to-point edges, and ELK's layered algorithm inserts a dummy
  // routing node for every layer each edge crosses — which ballooned
  // picorv32 to ~21 000 edges, a 13 000 × 63 000 px layout, and a ~7 s
  // solve. Schematic tools don't route clock/reset anyway (they're shown
  // as implied global nets), so skipping them keeps the datapath
  // connectivity that actually drives a readable, compact layout. Edges
  // stay 'simple' (1 source → 1 target) as ELK's layered algorithm
  // requires — it rejects multi-endpoint hyperedges.
  //
  // The edges come from the enumeration the schematic graph is built
  // from, with their ids unchanged: a skipped net renumbers nothing, so a
  // routed edge's id names the same wire in the graph.
  //
  // With summary boxes on ([fanout]), "too wide" means more sinks than the
  // limit, and such a net is not skipped whole: its first sinks are routed
  // and the rest gathered into boxes (`fanout_summary_plan.dart`). That is
  // planned below, once the selector banks are known, since a bank's cells
  // take no part in it. With them off the input is byte for byte what it
  // was before boxes existed.
  bool tooWide(NetEdges group) => fanout.enabled
      ? _distinctSinkCount(group.edges) > fanout.limit
      : group.edges.length > highFanoutEdgeCap;
  final routed = <SchematicEdge>[];
  for (final group in netEdges) {
    if (stepDue()) yield null;
    if (tooWide(group)) continue;
    for (final edge in group.edges) {
      if (only != null && !only.edgeIds.contains(edge.id)) continue;
      routed.add(edge);
    }
  }

  // A bank of cells that feeds one `$pmux` select input goes to the engine
  // as one node and one wire (see `selector_bank.dart`); the layout is
  // expanded back to the bank's cells by [expandSelectorBanks]. A scope with
  // no bank keeps its input byte for byte.
  var banks = const <SelectorBank>[];
  if (foldSelectorBanks) {
    final layoutCells = <Cell>[];
    for (final cell in module.cells.values) {
      if (only == null || only.cellIds.contains(cell.name)) {
        layoutCells.add(cell);
      }
      if (stepDue()) yield null;
    }
    final found = WorkStepResult<List<SelectorBank>>();
    yield* findSelectorBanksSteps(
      layoutCells,
      routed,
      found,
      drawnBuiltIn: (cell) =>
          symbols[cell.type] == null &&
          !(liberty[cell.type]?.hasSupplyPins ?? false),
    );
    banks = found.value;
  }
  if (banks.isNotEmpty) {
    // The bank's cells' inputs are on nets too wide to route; the driver
    // that reaches most of them goes to the engine as one more wire, into
    // the bank's west face (see `attachSelectorBankInputs`).
    final present = <String>{
      for (final child in children) ...[
        child['id']! as String,
        for (final port
            in (child['ports'] as List<Object?>? ?? const <Object?>[])
                .cast<Map<String, Object?>>())
          port['id']! as String,
      ],
    };
    yield null;
    final unrouted = <SchematicEdge>[];
    for (final group in netEdges) {
      if (tooWide(group)) {
        for (final edge in group.edges) {
          if (only == null || only.edgeIds.contains(edge.id)) {
            unrouted.add(edge);
          }
        }
      }
      if (stepDue()) yield null;
    }
    banks = attachSelectorBankInputs(banks, unrouted, placed: present.contains);
    yield null;
  }

  // The wires in enumeration order: every wire of a net narrow enough to
  // route, and with summary boxes on, the first sinks' wires of each net too
  // wide; then each such net's stack of boxes and its one wire.
  final stacks = <FanoutStack>[];
  if (!fanout.enabled) {
    for (final edge in routed) {
      edges.add(_elkEdge(edge));
      if (stepDue()) yield null;
    }
  } else {
    final bankCells = <String>{
      for (final bank in banks)
        for (final cell in bank.cells) cell.id,
    };
    Map<String, Cell>? cellsByName;
    for (final group in netEdges) {
      if (stepDue()) yield null;
      final kept = <SchematicEdge>[
        for (final edge in group.edges)
          if (only == null || only.edgeIds.contains(edge.id)) edge,
      ];
      if (!tooWide(group)) {
        for (final edge in kept) {
          edges.add(_elkEdge(edge));
        }
        continue;
      }
      // A net a bank's cell drives stays unrouted, as before boxes existed:
      // the bank's node carries no pins of its cells for a wire to leave.
      if (kept.any(
        (edge) => bankCells.contains(cellIdOfPinId(edge.sourcePortId)),
      )) {
        continue;
      }
      final plan = planFanoutNet(
        group.netId,
        kept,
        options: fanout,
        cells: cellsByName ??= <String, Cell>{
          for (final cell in module.cells.values) cell.name: cell,
        },
        liberty: liberty,
        excludedCells: bankCells,
      );
      for (final edge in plan.routed) {
        edges.add(_elkEdge(edge));
      }
      if (plan.stack case final stack?) stacks.add(stack);
    }
    for (final stack in stacks) {
      children.add(stack.elkNode());
      edges.add(stack.elkEdge());
    }
  }
  if (banks.isNotEmpty) {
    yield null;
    _foldSelectorBanks(banks, children, edges);
  }

  // For a large dense scope the layered solve dominates wall-time —
  // picorv32's 1 599-cell core measured ~4.5 s on the elkjs engine NetCrux
  // used before elkrs. Two knobs roughly halve it with comparable layout
  // quality:
  //  * `thoroughness: 1` — a single crossing-minimization pass instead of
  //    the default multi-pass search.
  //  * `cycleBreaking: DEPTH_FIRST` — cheaper than the default greedy
  //    minimal-reversal search, which is costly on the many feedback loops a
  //    register-heavy netlist has (every flop's Q→D is a cycle).
  // Measured on picorv32: 4.5 s → ~2 s, bounds comparable. Gated to large
  // scopes only — small modules are already instant and keep the
  // higher-quality defaults (DEPTH_FIRST can reverse a few more edges, very
  // slightly hurting the left-to-right signal-flow reading you'd want when
  // studying a small datapath up close).
  const largeScopeCellThreshold = 500;
  final layoutOptions = <String, Object?>{
    'elk.algorithm': 'layered',
    'elk.direction': 'RIGHT',
    'elk.spacing.nodeNode': '20',
    'elk.layered.spacing.nodeNodeBetweenLayers': '30',
    if (cellCount > largeScopeCellThreshold) ...<String, Object?>{
      'elk.layered.thoroughness': '1',
      'elk.layered.cycleBreaking.strategy': 'DEPTH_FIRST',
    },
  };
  result.value = (
    input: <String, Object?>{
      'id': 'root',
      'layoutOptions': layoutOptions,
      'children': children,
      'edges': edges,
    },
    banks: banks,
    fanouts: stacks,
  );
}

/// The ELK edge of [edge]: one source pin, one target pin.
Map<String, Object?> _elkEdge(SchematicEdge edge) => <String, Object?>{
  'id': edge.id,
  'sources': <String>[edge.sourcePortId],
  'targets': <String>[edge.targetPortId],
};

/// How many distinct sink pins [edges] reach.
int _distinctSinkCount(List<SchematicEdge> edges) =>
    <String>{for (final edge in edges) edge.targetPortId}.length;

/// How often this isolate has built a layout input and parsed a layout
/// result: the test seam that shows where [ElkLayoutService.layout] does
/// that work. Each isolate has its own counts, so work done on another
/// isolate leaves the caller's at zero. Nothing but tests reads them.
abstract final class ElkLayoutWorkCounts {
  /// Calls of [buildElkLayoutInput] on this isolate.
  static int inputBuilds = 0;

  /// Calls of [parseElkLayout] on this isolate.
  static int resultParses = 0;
}

/// One scope's ELK input, built, encoded and keyed: everything
/// [ElkLayoutService.layout] needs before the cache lookups and the solve.
@immutable
class PreparedElkInput {
  /// Creates a prepared input.
  const PreparedElkInput({
    required this.json,
    required this.cacheKey,
    required this.banks,
    this.fanouts = const <FanoutStack>[],
  });

  /// The input document the engine solves, `jsonEncode` of
  /// [buildElkLayoutInput]'s input.
  final String json;

  /// The layout caches' key for [json] ([elkLayoutCacheKey]).
  final String cacheKey;

  /// The selector banks folded into the input, for [parseElkLayout].
  final List<SelectorBank> banks;

  /// The summary-box stacks folded into the input, for [parseElkLayout].
  final List<FanoutStack> fanouts;
}

/// What [ElkLayoutService.layout] lays out: a scope's module and the options
/// [buildElkInput] takes, in one value that can cross to another isolate.
@immutable
class ElkInputRequest {
  /// Creates a request.
  const ElkInputRequest(
    this.module, {
    this.symbols = CellSymbolGeometries.none,
    this.liberty = LibertyCellSymbols.none,
    this.only,
    this.fanout = FanoutSummaryOptions.off,
  });

  /// The scope's module.
  final Module module;

  /// As for [buildElkInput].
  final CellSymbolGeometries symbols;

  /// As for [buildElkInput].
  final LibertyCellSymbols liberty;

  /// As for [buildElkInput].
  final ElkSubgraph? only;

  /// As for [buildElkInput].
  final FanoutSummaryOptions fanout;
}

/// Builds [request]'s ELK input, encodes it and keys it. Pure, so it runs on
/// any isolate; the text and the key are the same wherever it runs.
PreparedElkInput prepareElkInput(ElkInputRequest request) {
  final (:input, :banks, :fanouts) = buildElkLayoutParts(
    request.module,
    symbols: request.symbols,
    liberty: request.liberty,
    only: request.only,
    fanout: request.fanout,
  );
  final json = jsonEncode(input);
  return PreparedElkInput(
    json: json,
    cacheKey: elkLayoutCacheKey(json),
    banks: banks,
    fanouts: fanouts,
  );
}

/// The engine's result document [resultJson] as the layout of every cell:
/// parsed, with each of [banks]' cells placed ([expandSelectorBanks]) and
/// each of [fanouts]' summary boxes placed ([expandFanoutStacks]).
/// Throws [LayoutException] when the result is not a JSON object. Pure, so
/// it runs on any isolate.
NetlistLayout parseElkLayout(
  String resultJson,
  List<SelectorBank> banks, [
  List<FanoutStack> fanouts = const <FanoutStack>[],
]) {
  ElkLayoutWorkCounts.resultParses++;
  final decoded = jsonDecode(resultJson);
  if (decoded is! Map<String, Object?>) {
    throw const LayoutException(
      'the layout engine returned a non-object layout result',
    );
  }
  return expandFanoutStacks(
    expandSelectorBanks(NetlistLayout.fromJson(decoded), banks),
    fanouts,
  );
}

/// Bumped when the layout result format or the engine changes, to
/// invalidate persisted layouts (the input-derived part of the key already
/// covers changes to [buildElkInput]). `elk2`: a net above the high-fanout
/// limit is routed to its first sinks and gains summary boxes, so a scope
/// with such a net has a new input; the bump makes sure no layout persisted
/// before that is read back for any scope.
const String _cacheVersion = 'elk2';

/// Stable, cross-session cache key for a layout. The input JSON fully
/// determines the layout (it folds in the module structure AND the
/// [buildElkInput] options), so a content hash of it — plus its length to
/// make a hash collision astronomically unlikely, plus the engine version —
/// is a safe key. Uses FNV-1a so it is deterministic across runs (unlike
/// `String.hashCode`).
String elkLayoutCacheKey(String inputJson) => elkLayoutCacheKeyFor(
  inputJson.length,
  fnv1a32Of(inputJson, fnv1a32Seed, 0, inputJson.length),
);

/// The cache key of an input of [length] code units whose FNV-1a hash is
/// [hash]; [elkLayoutCacheKey] for a hash taken in slices.
String elkLayoutCacheKeyFor(int length, int hash) =>
    '${_cacheVersion}_${length}_${hash.toRadixString(16)}';

/// The FNV-1a 32-bit offset basis, the hash of nothing.
const int fnv1a32Seed = 0x811c9dc5;

/// [hash] carried over code units `start` to `end` of [input], each as its
/// low byte then its high byte, so a hash taken over consecutive slices is
/// the hash of the whole.
int fnv1a32Of(String input, int hash, int start, int end) {
  var h = hash;
  for (var i = start; i < end; i++) {
    final code = input.codeUnitAt(i);
    h ^= code & 0xff;
    h = (h * 0x01000193) & 0xffffffff;
    h ^= (code >> 8) & 0xff;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// Replaces each of [banks]' cells in [children] by the bank's one node, at
/// the place of its first cell, and its wires in [edges] by the bank's one
/// wire, at the place of its first wire, followed by the wire of the bank's
/// input when it has one.
void _foldSelectorBanks(
  List<SelectorBank> banks,
  List<Map<String, Object?>> children,
  List<Map<String, Object?>> edges,
) {
  final bankOfCell = <String, SelectorBank>{
    for (final bank in banks)
      for (final cell in bank.cells) cell.id: bank,
  };
  final bankOfWire = <String, SelectorBank>{
    for (final bank in banks)
      for (final wire in bank.wires) wire.id: bank,
  };
  void fold(
    List<Map<String, Object?>> items,
    Map<String, SelectorBank> owner,
    List<Map<String, Object?>> Function(SelectorBank bank) standIn,
  ) {
    final done = <SelectorBank>{};
    final kept = <Map<String, Object?>>[];
    for (final item in items) {
      final bank = owner[item['id']];
      if (bank == null) {
        kept.add(item);
      } else if (done.add(bank)) {
        kept.addAll(standIn(bank));
      }
    }
    items
      ..clear()
      ..addAll(kept);
  }

  fold(children, bankOfCell, (bank) => [bank.elkNode()]);
  fold(edges, bankOfWire, (bank) => bank.elkEdges());
}

/// The ELK `port.side` of a cell pin with [direction]: `WEST` for an input,
/// `EAST` for an output or inout.
///
/// A pin with no recorded direction is an input, the same fallback
/// `SchematicGraphBuilder` uses, so the face ELK puts it on agrees with the
/// pin the canvas draws and with the edges, which treat it as a sink. A
/// selector bank's cells (`selector_bank.dart`) take their faces from here
/// too.
String elkPortSideFor(PortDirection? direction) {
  switch (direction) {
    case PortDirection.input:
    case null:
      return 'WEST';
    case PortDirection.output:
    case PortDirection.inout:
      return 'EAST';
  }
}

/// The spacing between two pins on one face of a symbol-bearing node, in
/// layout units: the ten per pin a built-in node's height allows.
const double symbolPinPitch = 10;

/// The ELK node for [cell], drawn with the custom symbol [geometry]: sized
/// by [symbolCellNodeSize], with `FIXED_POS` ports at [symbolPortCentres],
/// so the drawing fills the node and each anchored pin sits on the face and
/// at the place its anchor names.
Map<String, Object?> _symbolCellNode(Cell cell, CellSymbolGeometry geometry) {
  final faces = symbolPortFaces(cell, geometry);
  final size = symbolCellNodeSize(
    faces.values,
    geometry.aspect,
    requestedHeight: geometry.requestedHeight,
  );
  final centres = symbolPortCentres(cell, geometry, faces, size);
  const portSize = 4.0;
  const half = portSize / 2;
  final ports = <Map<String, Object?>>[
    for (final portName in cell.connections.keys)
      () {
        // Both maps are built over these same `connections` keys, so every
        // port has a face and a centre.
        final side = faces[portName]!;
        final c = centres[portName]!;
        final (x, y) = switch (side) {
          'WEST' => (-portSize, c - half),
          'EAST' => (size.width, c - half),
          'NORTH' => (c - half, -portSize),
          _ => (c - half, size.height),
        };
        return <String, Object?>{
          'id': '${cell.name}:$portName',
          'width': portSize,
          'height': portSize,
          'x': _round2(x),
          'y': _round2(y),
          'layoutOptions': <String, Object?>{'elk.port.side': side},
        };
      }(),
  ];
  return <String, Object?>{
    'id': cell.name,
    'width': size.width,
    'height': size.height,
    'labels': <Map<String, Object?>>[
      <String, Object?>{'text': '${cell.name}\\n(${cell.type})'},
    ],
    'ports': ports,
    'layoutOptions': const <String, Object?>{
      'elk.portConstraints': 'FIXED_POS',
    },
  };
}

double _round2(double value) => (value * 100).roundToDouble() / 100;

/// The ELK face (`WEST`, `EAST`, `NORTH` or `SOUTH`) of each pin of [cell]
/// under the symbol [geometry], by port name in `connections` order.
///
/// A pin whose name equals an anchor's port name goes on the anchor's side.
/// Any other pin keeps the face its direction gives it ([elkPortSideFor]).
/// Anchors that name no pin of the cell are ignored.
@visibleForTesting
Map<String, String> symbolPortFaces(Cell cell, CellSymbolGeometry geometry) {
  return <String, String>{
    for (final portName in cell.connections.keys)
      portName: switch (geometry.anchors[portName]?.side) {
        PortAnchorSide.left => 'WEST',
        PortAnchorSide.right => 'EAST',
        PortAnchorSide.top => 'NORTH',
        PortAnchorSide.bottom => 'SOUTH',
        null => elkPortSideFor(cell.portDirections[portName]),
      },
  };
}

/// The node size of a symbol-bearing cell whose pins sit on [faces], for a
/// drawing of [aspect] (width over height).
///
/// Each face must hold its pins at [symbolPinPitch] with the same margin a
/// built-in node keeps: the west and east faces need a height of
/// `32 + 10 × pins` for the busier of the two, the north and south faces
/// the same in width. The node is the smallest rectangle of the drawing's
/// aspect that meets both, rounded to hundredths, made taller (at the same
/// aspect) when the symbol asks for a [requestedHeight] above that.
///
/// Public so a symbol's author (the Pro Symlib importer) can draw at the
/// size the node will have.
({double width, double height}) symbolCellNodeSize(
  Iterable<String> faces,
  double aspect, {
  double? requestedHeight,
}) {
  var west = 0;
  var east = 0;
  var north = 0;
  var south = 0;
  for (final face in faces) {
    switch (face) {
      case 'WEST':
        west++;
      case 'EAST':
        east++;
      case 'NORTH':
        north++;
      default:
        south++;
    }
  }
  final minHeight = 32 + symbolPinPitch * math.max(west, east);
  final minWidth = 32 + symbolPinPitch * math.max(north, south);
  final height = math.max(
    math.max(minHeight, minWidth / aspect),
    requestedHeight ?? 0,
  );
  return (width: _round2(height * aspect), height: _round2(height));
}

/// Where each pin of [cell] sits along its face, measured from the face's
/// top (west and east) or left (north and south) end, in layout units.
///
/// An anchored pin asks for its anchor's position along the face (`y` on
/// the west and east faces, `x` on the north and south), scaled to the
/// face. Unanchored pins on a face ask for even spacing among themselves.
/// [spreadAlongFace] then keeps every pin at least [symbolPinPitch] from
/// its neighbours and clear of the corners, moving pins that ask for the
/// same place apart around it in declaration order.
@visibleForTesting
Map<String, double> symbolPortCentres(
  Cell cell,
  CellSymbolGeometry geometry,
  Map<String, String> faces,
  ({double width, double height}) size,
) {
  final result = <String, double>{};
  for (final face in const <String>['WEST', 'EAST', 'NORTH', 'SOUTH']) {
    final names = <String>[
      for (final entry in faces.entries)
        if (entry.value == face) entry.key,
    ];
    if (names.isEmpty) continue;
    final vertical = face == 'WEST' || face == 'EAST';
    final length = vertical ? size.height : size.width;
    final unanchored = <String>[
      for (final name in names)
        if (geometry.anchors[name] == null) name,
    ];
    final desired = <double>[
      for (final name in names)
        () {
          final anchor = geometry.anchors[name];
          final fraction = anchor == null
              ? (unanchored.indexOf(name) + 1) / (unanchored.length + 1)
              : (vertical ? anchor.y : anchor.x).clamp(0.0, 1.0);
          return fraction * length;
        }(),
    ];
    final placed = spreadAlongFace(desired, length, symbolPinPitch);
    for (var i = 0; i < names.length; i++) {
      result[names[i]] = placed[i];
    }
  }
  return result;
}

/// Moves the points [desired] along a segment of [length] as little as
/// possible so that no two are closer than [pitch] and none is nearer an
/// end than half a pitch, keeping their order (ties in input order).
///
/// Points that crowd together are spread evenly around their mean, then the
/// group is slid back inside the segment. When they cannot fit at [pitch]
/// at all, they are spaced evenly along the whole segment instead.
@visibleForTesting
List<double> spreadAlongFace(
  List<double> desired,
  double length,
  double pitch,
) {
  final n = desired.length;
  if (n == 0) return const <double>[];
  final low = math.min(pitch / 2, length / 2);
  final high = length - low;
  final order = List<int>.generate(n, (i) => i)
    ..sort((a, b) {
      final byPosition = desired[a].compareTo(desired[b]);
      return byPosition != 0 ? byPosition : a.compareTo(b);
    });
  final placed = List<double>.filled(n, 0);
  if (pitch * (n - 1) > high - low) {
    for (var k = 0; k < n; k++) {
      placed[order[k]] = length * (k + 1) / (n + 1);
    }
    return placed;
  }
  // Each group: how many points, and the sum of where they asked to be.
  final counts = <int>[];
  final sums = <double>[];
  double first(int g) {
    final span = pitch * (counts[g] - 1);
    final start = sums[g] / counts[g] - span / 2;
    return start.clamp(low, high - span);
  }

  for (final i in order) {
    counts.add(1);
    sums.add(desired[i].clamp(low, high));
    while (counts.length > 1) {
      final last = counts.length - 1;
      final previousEnd = first(last - 1) + pitch * counts[last - 1];
      if (previousEnd <= first(last) + 1e-9) break;
      counts[last - 1] += counts[last];
      sums[last - 1] += sums[last];
      counts.removeLast();
      sums.removeLast();
    }
  }
  var k = 0;
  for (var g = 0; g < counts.length; g++) {
    final start = first(g);
    for (var j = 0; j < counts[g]; j++) {
      placed[order[k++]] = start + pitch * j;
    }
  }
  return placed;
}

/// The cells of [module] drawn with a custom symbol, by cell name, each with
/// the names of its pins that an anchor names exactly: the pins the canvas
/// labels. A cell whose symbol anchors none of its pins maps to an empty
/// set. Pins are matched by name only, never by order or position.
Map<String, Set<String>> symbolCellAnchoredPorts(
  Module module,
  CellSymbolGeometries symbols,
) {
  if (symbols.isEmpty) return const <String, Set<String>>{};
  final result = <String, Set<String>>{};
  for (final cell in module.cells.values) {
    final geometry = symbols[cell.type];
    if (geometry == null) continue;
    result[cell.name] = <String>{
      for (final portName in cell.connections.keys)
        if (geometry.anchors.containsKey(portName)) portName,
    };
  }
  return result;
}
