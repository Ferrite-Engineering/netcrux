// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/fanout_summary_plan.dart';
import 'package:netcrux/services/layout/selector_bank.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/work_steps.dart';

/// Where [ElkLayoutService.layout] builds a scope's ELK input and reads the
/// engine's result: the two steps around the solve whose cost grows with
/// the scope. On a 100,000-cell scope each is seconds of work, and done on
/// the UI isolate in one piece it froze the window for that long, once when
/// the layout started and once when it finished. Before either, the scope's
/// schematic ([schematicScope], [ElkLayoutService.schematicScope]), a few
/// hundred milliseconds on such a scope, is built in steps between frames.
///
/// Every kind produces the same input text, the same cache key, the same
/// layout and the same schematic; they differ only in where the work runs.
abstract class ElkLayoutPrep {
  const ElkLayoutPrep._();

  /// On the calling isolate, in one piece: the [ElkLayoutService]
  /// `solverFactory` seam's default, where a test's fake async clock would
  /// never see another isolate finish.
  const factory ElkLayoutPrep.inline() = _InlinePrep;

  /// On another isolate (desktop). The scope's module is sent across in
  /// slices sized to take about [sliceBudget] of the calling isolate's time
  /// each, with the event loop free between them, because copying a large
  /// module to another isolate in one message costs the sender about half
  /// of what building its input does. The input is built, encoded and
  /// keyed there and handed back without a copy. The result is parsed on
  /// another isolate too: the result text crosses without a copy, and so
  /// does the parsed layout. A module of fewer than [inlineBelow] entries
  /// (ports, cells, nets and memories) and a result shorter than
  /// [parseInlineBelow] characters are handled on the calling isolate,
  /// where they cost less than starting an isolate, and so is a cone view's
  /// input ([ElkInputRequest.only]), a small part of a scope that may be too
  /// large to copy.
  ///
  /// The scope's schematic ([schematicScope]) of a module of [inlineBelow]
  /// entries or more is built on the calling isolate in steps of about
  /// [sliceBudget], with the event loop free between them, not on another
  /// isolate: the isolates share one heap, and the pauses the other
  /// isolate's copy of the module and its allocations cause the calling
  /// isolate are longer than the steps (on a 100,000-cell scope, 137 to 226
  /// ms against 9 to 15 ms in
  /// `test/benchmarks/layout_pipeline_bench_test.dart`).
  const factory ElkLayoutPrep.offIsolate({
    int inlineBelow,
    int parseInlineBelow,
    Duration sliceBudget,
  }) = _IsolatePrep;

  /// On the calling isolate, in slices of about [budget] with the event
  /// loop free between them, so frames keep coming (web, which has no
  /// isolates). The input's encoding and hash, the result's reading and the
  /// scope's schematic ([schematicScope], [SchematicGraphBuilder.scopeSteps])
  /// and the input's build ([buildElkLayoutPartsSteps]) are sliced finely;
  /// the result's JSON decode runs as one step (on the web it is the
  /// browser's `JSON.parse`, which cannot be paused).
  const factory ElkLayoutPrep.sliced({Duration budget}) = _SlicedPrep;

  /// Builds, encodes and keys [request]'s input ([prepareElkInput]).
  /// When [abandon] completes, stops as soon as it can and completes with
  /// [LayoutCancelledException].
  Future<PreparedElkInput> prepare(
    ElkInputRequest request, {
    Future<void>? abandon,
  });

  /// Reads the engine's [resultJson] into the layout of every cell and
  /// summary box ([parseElkLayout]). [abandon] as for [prepare].
  Future<NetlistLayout> parse(
    String resultJson,
    List<SelectorBank> banks, {
    List<FanoutStack> fanouts = const <FanoutStack>[],
    Future<void>? abandon,
  });

  /// The scope [scope] of [model] as the schematic draws it, with the cell
  /// libraries [liberty] ([SchematicGraphBuilder.scope]): the graph the
  /// canvas paints and the module the layout lays out. Every kind gives
  /// the same graph, with the same cell, pin and edge ids, and the same
  /// module. On a 100,000-cell scope this is a few hundred milliseconds of
  /// work, done before the layout input is built, and done on the UI
  /// isolate in one piece it froze the window after "Lay out anyway".
  /// [abandon] as for [prepare].
  Future<SchematicScope> schematicScope(
    NetlistModel model,
    Module scope, {
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    Future<void>? abandon,
  });
}

class _InlinePrep extends ElkLayoutPrep {
  const _InlinePrep() : super._();

  @override
  Future<PreparedElkInput> prepare(
    ElkInputRequest request, {
    Future<void>? abandon,
  }) async => prepareElkInput(request);

  @override
  Future<SchematicScope> schematicScope(
    NetlistModel model,
    Module scope, {
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    Future<void>? abandon,
  }) async => SchematicGraphBuilder(liberty: liberty).scope(model, scope);

  @override
  Future<NetlistLayout> parse(
    String resultJson,
    List<SelectorBank> banks, {
    List<FanoutStack> fanouts = const <FanoutStack>[],
    Future<void>? abandon,
  }) async => parseElkLayout(resultJson, banks, fanouts);
}

// ── Off the calling isolate ─────────────────────────────────────────────

class _IsolatePrep extends ElkLayoutPrep {
  const _IsolatePrep({
    this.inlineBelow = 2048,
    this.parseInlineBelow = 1 << 18,
    this.sliceBudget = const Duration(milliseconds: 4),
  }) : super._();

  final int inlineBelow;
  final int parseInlineBelow;
  final Duration sliceBudget;

  @override
  Future<PreparedElkInput> prepare(
    ElkInputRequest request, {
    Future<void>? abandon,
  }) async {
    final module = request.module;
    final entries =
        module.ports.length +
        module.cells.length +
        module.nets.length +
        module.memories.length;
    // A cone view's input is built here as it always was: it is a small
    // part of the scope, and sending the whole scope's module across for it
    // would cost the calling isolate more, in total, than the build, and
    // hold a second copy of a scope that may be far too large to lay out.
    if (request.only != null || entries < inlineBelow) {
      return prepareElkInput(request);
    }
    return await _prepareOnWorker(request, sliceBudget, abandon);
  }

  @override
  Future<SchematicScope> schematicScope(
    NetlistModel model,
    Module scope, {
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    Future<void>? abandon,
  }) async {
    final entries =
        scope.ports.length +
        scope.cells.length +
        scope.nets.length +
        scope.memories.length;
    if (entries < inlineBelow) {
      return SchematicGraphBuilder(liberty: liberty).scope(model, scope);
    }
    return await _schematicInSteps(
      model,
      scope,
      liberty,
      _Slicer(sliceBudget, abandon),
    );
  }

  @override
  Future<NetlistLayout> parse(
    String resultJson,
    List<SelectorBank> banks, {
    List<FanoutStack> fanouts = const <FanoutStack>[],
    Future<void>? abandon,
  }) async {
    if (resultJson.length < parseInlineBelow) {
      return parseElkLayout(resultJson, banks, fanouts);
    }
    final outcome = await _runOnIsolate(
      _ParseJob(resultJson, banks, fanouts),
      abandon,
    );
    return _settle<NetlistLayout>(
      outcome,
      'the layout result could not be read',
    );
  }
}

/// Marks an abandoned worker in place of its outcome.
const Object _abandonedMark = Object();

/// What a worker sends back when its work threw: the error's text, and
/// whether it was a [LayoutException], whose text is the user's message.
class _PrepFailure {
  const _PrepFailure(this.message, {required this.layout});

  final String message;
  final bool layout;
}

/// [outcome], what a worker sent back, as its value of type [T], or the
/// exception it stands for: [LayoutCancelledException] when abandoned,
/// [LayoutException] (prefixed with [what] unless it was one on the
/// worker) when the work threw or the worker died.
T _settle<T>(Object? outcome, String what) {
  if (outcome is T) return outcome;
  if (identical(outcome, _abandonedMark)) {
    throw const LayoutCancelledException();
  }
  if (outcome is _PrepFailure) {
    throw LayoutException(
      outcome.layout ? outcome.message : '$what: ${outcome.message}',
    );
  }
  // An uncaught error (`[error, stack]` from `onError`) or an exit with no
  // result (`null` from `onExit`).
  if (outcome is List && outcome.isNotEmpty) {
    throw LayoutException('$what: ${outcome.first}');
  }
  throw LayoutException('$what: the worker stopped');
}

/// The parse, as a job for [_runOnIsolate]. A class rather than a closure
/// so that only the result text, the banks and the stacks cross to the
/// isolate.
class _ParseJob {
  const _ParseJob(this.resultJson, this.banks, this.fanouts);

  final String resultJson;
  final List<SelectorBank> banks;
  final List<FanoutStack> fanouts;

  Object? run() => parseElkLayout(resultJson, banks, fanouts);
}

/// Runs [job] on a new isolate and returns what it sent back: its result,
/// a [_PrepFailure], or [_abandonedMark] when [abandon] completed first, in
/// which case the isolate is killed.
Future<Object?> _runOnIsolate(_ParseJob job, Future<void>? abandon) async {
  final port = RawReceivePort();
  final outcome = Completer<Object?>();
  void onMessage(Object? message) {
    if (!outcome.isCompleted) outcome.complete(message);
  }

  port.handler = onMessage;
  Isolate? isolate;
  var abandoned = false;
  unawaited(
    abandon?.then((_) {
      abandoned = true;
      isolate?.kill(priority: Isolate.immediate);
      if (!outcome.isCompleted) outcome.complete(_abandonedMark);
    }),
  );
  try {
    isolate = await Isolate.spawn<(_ParseJob, SendPort)>(
      _parseEntry,
      (job, port.sendPort),
      debugName: 'elk-layout-parse',
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    if (abandoned) isolate.kill(priority: Isolate.immediate);
    return await outcome.future;
  } finally {
    port.close();
  }
}

void _parseEntry((_ParseJob, SendPort) message) {
  final (job, reply) = message;
  Object? result;
  try {
    result = job.run();
  } on LayoutException catch (e) {
    result = _PrepFailure(e.message, layout: true);
  } on Object catch (e) {
    result = _PrepFailure('$e', layout: false);
  }
  // Hands the result over without a copy.
  Isolate.exit(reply, result);
}

/// The parts of a module, by the order [_ModuleSlice.section] numbers them.
enum _Section { ports, cells, nets, memories }

/// The first message to the input worker: everything but the module's
/// large maps, which follow in [_ModuleSlice]s.
class _ModuleHeader {
  const _ModuleHeader(this.request);

  /// The request with an empty module of the right name and attributes.
  final ElkInputRequest request;
}

/// A run of one of the module's maps, in its iteration order.
class _ModuleSlice {
  const _ModuleSlice(this.section, this.keys, this.values);

  final _Section section;
  final List<String> keys;
  final List<Object?> values;
}

/// The last message to the input worker: build.
class _ModuleEnd {
  const _ModuleEnd();
}

/// Sends [request]'s module to a new isolate in slices, builds its input
/// there ([prepareElkInput]) and returns it.
Future<PreparedElkInput> _prepareOnWorker(
  ElkInputRequest request,
  Duration sliceBudget,
  Future<void>? abandon,
) async {
  final port = RawReceivePort();
  final ready = Completer<SendPort>();
  final outcome = Completer<Object?>();
  void onMessage(Object? message) {
    if (message is SendPort && !ready.isCompleted) {
      ready.complete(message);
    } else if (!outcome.isCompleted) {
      outcome.complete(message);
    }
  }

  port.handler = onMessage;
  Isolate? isolate;
  var abandoned = false;
  unawaited(
    abandon?.then((_) {
      abandoned = true;
      isolate?.kill(priority: Isolate.immediate);
      if (!outcome.isCompleted) outcome.complete(_abandonedMark);
    }),
  );
  try {
    isolate = await Isolate.spawn<SendPort>(
      _inputWorkerEntry,
      port.sendPort,
      debugName: 'elk-layout-input',
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    if (abandoned) isolate.kill(priority: Isolate.immediate);
    final first = await Future.any<Object?>(<Future<Object?>>[
      ready.future,
      outcome.future,
    ]);
    if (first is SendPort) {
      final module = request.module;
      first.send(
        _ModuleHeader(
          ElkInputRequest(
            Module(
              name: module.name,
              attributes: module.attributes,
              ports: const {},
              cells: const {},
              nets: const {},
            ),
            symbols: request.symbols,
            liberty: request.liberty,
            only: request.only,
            fanout: request.fanout,
          ),
        ),
      );
      final sender = _SliceSender(
        first,
        sliceBudget,
        () => outcome.isCompleted,
      );
      final sent =
          await sender.send(_Section.ports, module.ports) &&
          await sender.send(_Section.cells, module.cells) &&
          await sender.send(_Section.nets, module.nets) &&
          await sender.send(_Section.memories, module.memories);
      if (sent) first.send(const _ModuleEnd());
    }
    return _settle<PreparedElkInput>(
      await outcome.future,
      'the layout input could not be built',
    );
  } finally {
    port.close();
  }
}

/// Sends a module's maps in slices, each sized to cost about [budget] of
/// this isolate's time to copy, with the event loop free between them.
class _SliceSender {
  _SliceSender(this._to, Duration budget, this._stopped)
    : _budgetMicros = math.max(1, budget.inMicroseconds);

  final SendPort _to;
  final int _budgetMicros;
  final bool Function() _stopped;

  /// Entries in the next slice; adjusted after each send to the budget.
  int _size = 256;

  static const int _minSize = 16;
  static const int _maxSize = 1 << 16;

  /// Sends [map] as [section]. False when the worker finished or was
  /// abandoned before the last slice, which ends the transfer.
  Future<bool> send<V>(_Section section, Map<String, V> map) async {
    if (map.isEmpty) return !_stopped();
    final keys = map.keys.toList(growable: false);
    final values = map.values.toList(growable: false);
    var start = 0;
    while (start < keys.length) {
      if (_stopped()) return false;
      final end = math.min(keys.length, start + _size);
      final watch = Stopwatch()..start();
      _to.send(
        _ModuleSlice(
          section,
          keys.sublist(start, end),
          values.sublist(start, end),
        ),
      );
      final micros = math.max(1, watch.elapsedMicroseconds);
      // Halfway towards the size that would have taken the budget, so one
      // slow or fast slice does not swing the next.
      final ideal = (end - start) * _budgetMicros / micros;
      _size = ((_size + ideal) / 2).round().clamp(_minSize, _maxSize);
      start = end;
      // Let a frame, input and timers through.
      await Future<void>.delayed(Duration.zero);
    }
    return !_stopped();
  }
}

void _inputWorkerEntry(SendPort reply) {
  final commands = RawReceivePort();
  ElkInputRequest? header;
  final ports = <String, Port>{};
  final cells = <String, Cell>{};
  final nets = <String, Net>{};
  final memories = <String, Memory>{};
  void addAll<V>(Map<String, V> into, List<String> keys, List<Object?> values) {
    for (var i = 0; i < keys.length; i++) {
      into[keys[i]] = values[i] as V;
    }
  }

  void onMessage(Object? message) {
    switch (message) {
      case _ModuleHeader(:final request):
        header = request;
      case _ModuleSlice(:final section, :final keys, :final values):
        switch (section) {
          case _Section.ports:
            addAll(ports, keys, values);
          case _Section.cells:
            addAll(cells, keys, values);
          case _Section.nets:
            addAll(nets, keys, values);
          case _Section.memories:
            addAll(memories, keys, values);
        }
      case _ModuleEnd():
        commands.close();
        final request = header!;
        Object result;
        try {
          result = prepareElkInput(
            ElkInputRequest(
              Module(
                name: request.module.name,
                attributes: request.module.attributes,
                ports: ports,
                cells: cells,
                nets: nets,
                memories: memories,
              ),
              symbols: request.symbols,
              liberty: request.liberty,
              only: request.only,
              fanout: request.fanout,
            ),
          );
        } on LayoutException catch (e) {
          result = _PrepFailure(e.message, layout: true);
        } on Object catch (e) {
          result = _PrepFailure('$e', layout: false);
        }
        // Hands the input over without a copy.
        Isolate.exit(reply, result);
    }
  }

  commands.handler = onMessage;
  reply.send(commands.sendPort);
}

// ── In slices on the calling isolate ────────────────────────────────────

class _SlicedPrep extends ElkLayoutPrep {
  const _SlicedPrep({this.budget = const Duration(milliseconds: 8)})
    : super._();

  final Duration budget;

  @override
  Future<PreparedElkInput> prepare(
    ElkInputRequest request, {
    Future<void>? abandon,
  }) async {
    final slicer = _Slicer(budget, abandon);
    final built = WorkStepResult<ElkLayoutParts>();
    final steps = buildElkLayoutPartsSteps(
      request.module,
      built,
      symbols: request.symbols,
      liberty: request.liberty,
      only: request.only,
      fanout: request.fanout,
    ).iterator;
    while (steps.moveNext()) {
      if (slicer.due) await slicer.pause();
    }
    final (:input, :banks, :fanouts) = built.value;
    await slicer.pause();
    final json = await _encodeInSlices(input, slicer);
    var hash = fnv1a32Seed;
    const step = 1 << 16;
    for (var start = 0; start < json.length; start += step) {
      hash = fnv1a32Of(json, hash, start, math.min(json.length, start + step));
      if (slicer.due) await slicer.pause();
    }
    return PreparedElkInput(
      json: json,
      cacheKey: elkLayoutCacheKeyFor(json.length, hash),
      banks: banks,
      fanouts: fanouts,
    );
  }

  @override
  Future<SchematicScope> schematicScope(
    NetlistModel model,
    Module scope, {
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    Future<void>? abandon,
  }) => _schematicInSteps(model, scope, liberty, _Slicer(budget, abandon));

  @override
  Future<NetlistLayout> parse(
    String resultJson,
    List<SelectorBank> banks, {
    List<FanoutStack> fanouts = const <FanoutStack>[],
    Future<void>? abandon,
  }) async {
    final slicer = _Slicer(budget, abandon);
    await slicer.pause();
    ElkLayoutWorkCounts.resultParses++;
    final decoded = jsonDecode(resultJson);
    if (decoded is! Map<String, Object?>) {
      throw const LayoutException(
        'the layout engine returned a non-object layout result',
      );
    }
    await slicer.pause();
    // [NetlistLayout.fromJson], a slice at a time.
    final children = decoded['children'] as List<Object?>? ?? const <Object?>[];
    final nodes = <NodePosition>[];
    for (final child in children) {
      if (child is Map<String, Object?>) {
        nodes.add(NodePosition.fromJson(child));
      }
      if (slicer.due) await slicer.pause();
    }
    final edgesRaw = decoded['edges'] as List<Object?>? ?? const <Object?>[];
    final edges = <EdgeRoute>[];
    for (final edge in edgesRaw) {
      if (edge is Map<String, Object?>) edges.add(EdgeRoute.fromJson(edge));
      if (slicer.due) await slicer.pause();
    }
    final layout = NetlistLayout(
      nodes: nodes,
      edges: edges,
      bounds: BoundingBox.fromJson(decoded),
    );
    return expandFanoutStacks(expandSelectorBanks(layout, banks), fanouts);
  }
}

/// Keeps a sliced task to [budget] of the event loop at a time.
class _Slicer {
  _Slicer(Duration budget, Future<void>? abandon)
    : _budgetMicros = budget.inMicroseconds {
    unawaited(abandon?.then((_) => _abandoned = true));
  }

  final int _budgetMicros;
  final Stopwatch _watch = Stopwatch()..start();
  bool _abandoned = false;

  /// Whether this slice has used its budget.
  bool get due => _watch.elapsedMicroseconds >= _budgetMicros;

  /// Gives the event loop a turn, then starts a new slice. Throws
  /// [LayoutCancelledException] once the work has been abandoned.
  Future<void> pause() async {
    await Future<void>.delayed(Duration.zero);
    if (_abandoned) throw const LayoutCancelledException();
    _watch.reset();
  }
}

/// [SchematicGraphBuilder.scope], its steps run with a pause whenever
/// [slicer]'s budget is used: the same graph and module, built between
/// frames.
Future<SchematicScope> _schematicInSteps(
  NetlistModel model,
  Module scope,
  LibertyCellSymbols liberty,
  _Slicer slicer,
) async {
  final result = WorkStepResult<SchematicScope>();
  final steps = SchematicGraphBuilder(
    liberty: liberty,
  ).scopeSteps(model, scope, result).iterator;
  while (steps.moveNext()) {
    if (slicer.due) await slicer.pause();
  }
  return result.value;
}

/// `jsonEncode(input)`, produced a list element at a time with a pause
/// whenever [s]'s budget is used: the same text, character for character,
/// since a JSON object or list without indentation is its members'
/// encodings joined by commas.
Future<String> _encodeInSlices(Map<String, Object?> input, _Slicer s) async {
  final out = StringBuffer('{');
  var firstEntry = true;
  for (final entry in input.entries) {
    if (!firstEntry) out.write(',');
    firstEntry = false;
    out
      ..write(jsonEncode(entry.key))
      ..write(':');
    final value = entry.value;
    if (value is List<Object?>) {
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        out.write(jsonEncode(value[i]));
        if (s.due) await s.pause();
      }
      out.write(']');
    } else {
      out.write(jsonEncode(value));
    }
  }
  out.write('}');
  return out.toString();
}
