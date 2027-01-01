// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, kIsWeb;
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/custom_cell_symbol/cell_symbol_geometry.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/liberty_cell_symbols.dart';
import 'package:netcrux/services/layout/elk_layout_core.dart';
import 'package:netcrux/services/layout/elk_layout_prep.dart';
// Conditional import: the desktop worker's solver factory opens the native
// elkrs engine. Web never reaches it.
import 'package:netcrux/services/layout/elk_solver_stub.dart'
    if (dart.library.io) 'package:netcrux/services/layout/elk_solver_io.dart';
// Conditional import: on web the solve runs in the browser, the elkrs port
// as WebAssembly in a Web Worker (no isolate). Off web
// `kElkWebSolverAvailable` is false and the isolate path is used.
import 'package:netcrux/services/layout/elk_web_solver_stub.dart'
    if (dart.library.js_interop) 'package:netcrux/services/layout/elk_web_solver_web.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';

export 'package:netcrux/services/layout/elk_layout_core.dart';
export 'package:netcrux/services/layout/elk_layout_prep.dart'
    show ElkLayoutPrep;

/// Async layout pipeline over the Eclipse Layout Kernel.
///
/// Lifecycle:
///   * Lazily start a worker isolate on the first [layout] call. The worker
///     opens the one desktop engine ([ElkSolver]), the vendored elkrs port
///     through `native/elk_ffi`; the browser runs the same port as
///     WebAssembly in a Web Worker. When the engine cannot be loaded the
///     layout fails with a [LayoutFailureKind.engineUnavailable]
///     [LayoutException] naming the file; there is no other engine.
///   * On each [layout] call, convert the [Module] to ELK input JSON
///     (see [buildElkInput]), solve, and parse the result via
///     [NetlistLayout.fromJson]. The conversion and the parse are done
///     where the service's [ElkLayoutPrep] says: off the calling isolate on
///     desktop, in slices between frames on web.
///
/// All failures (engine missing, input rejected, JSON parse error) surface
/// as [LayoutException]. The service is safe to share across multiple
/// layout requests.
class ElkLayoutService {
  /// Creates a service. [solverFactory] is the test seam: an in-process
  /// [ElkSolver] of any kind, solved on the calling isolate. Without it the
  /// solve runs on the worker isolate (desktop) or the browser's Web Worker
  /// (web).
  ///
  /// [prep] decides where the input is built and the result parsed. By
  /// default that is off the calling isolate on desktop
  /// ([ElkLayoutPrep.offIsolate]), in slices with frames between them on
  /// web ([ElkLayoutPrep.sliced]), and on the calling isolate with the
  /// [solverFactory] seam ([ElkLayoutPrep.inline]), where a test's fake
  /// async clock would never see another isolate finish.
  ElkLayoutService({
    ElkSolver Function()? solverFactory,
    LayoutDiskCache? diskCache,
    ElkLayoutPrep? prep,
    this.maxMemCacheEntries = 16,
    this.maxMemCacheBytes = 64 * 1024 * 1024,
    this.maxConeCacheEntries = 8,
  }) : _solverFactory = solverFactory,
       // The public param is `diskCache`; an initializing formal can't map
       // it to the private field without leaking the underscore into the
       // API.
       // ignore: prefer_initializing_formals
       _diskCache = diskCache,
       _prep =
           prep ??
           (kIsWeb
               ? const ElkLayoutPrep.sliced()
               : solverFactory != null
               ? const ElkLayoutPrep.inline()
               : const ElkLayoutPrep.offIsolate());

  /// Where [layout] builds the input and parses the result.
  final ElkLayoutPrep _prep;

  /// In-process solver factory (the test seam): when non-null, [layout]
  /// solves on the calling isolate with the solver it makes, whatever engine
  /// that is. When null (the production default), [layout] offloads the
  /// solve to a dedicated background isolate so a large scope's
  /// multi-second layout never blocks the UI isolate.
  final ElkSolver Function()? _solverFactory;
  ElkSolver? _solver;

  /// Persistent (cross-session) layout cache, or null when disabled (tests /
  /// web). Keyed by [elkLayoutCacheKey].
  final LayoutDiskCache? _diskCache;

  /// Maximum number of layouts retained in [_memCache].
  final int maxMemCacheEntries;

  /// Maximum summed [_MemCacheEntry.approxBytes] retained in [_memCache].
  final int maxMemCacheBytes;

  /// In-session LRU memory cache so re-navigating to a scope (A → B → A)
  /// returns instantly without re-solving. Keyed by [elkLayoutCacheKey].
  ///
  /// Bounded two ways — [maxMemCacheEntries] (count) and [maxMemCacheBytes]
  /// (summed result-JSON length, the size proxy for a parsed
  /// [NetlistLayout]) — because a session that walks a deep hierarchy visits
  /// one scope per node and each retained layout is megabytes for a large
  /// scope. Eviction is least-recently-used and never touches the entry
  /// being stored, so the scope the user is currently viewing always stays
  /// cached even when it alone exceeds the byte budget. Mirrors
  /// [ElaborationCacheService]'s policy.
  ///
  /// `Map` preserves insertion order; the LRU ordering is maintained by
  /// removing and re-inserting an entry on read.
  final Map<String, _MemCacheEntry> _memCache = <String, _MemCacheEntry>{};

  int _memCacheBytes = 0;

  /// Maximum number of cone-view layouts retained in [_coneCache].
  final int maxConeCacheEntries;

  /// In-session LRU memory cache of cone-view layouts (a layout of part of
  /// a scope), keyed by [elkLayoutCacheKey] like [_memCache] but separate
  /// from it,
  /// so a run of cone views never pushes a whole scope's layout out.
  final Map<String, NetlistLayout> _coneCache = <String, NetlistLayout>{};

  /// Number of layouts currently held in the in-session memory cache.
  @visibleForTesting
  int get memCacheLength => _memCache.length;

  /// Number of cone-view layouts currently held in their memory cache.
  @visibleForTesting
  int get coneCacheLength => _coneCache.length;

  /// Summed size proxy of the layouts currently held in the memory cache.
  @visibleForTesting
  int get memCacheBytes => _memCacheBytes;

  _ElkLayoutIsolate? _isolate;

  /// The engine the worker isolate announced, or `null` before one is
  /// ready (and in-process, for the test seam).
  @visibleForTesting
  String? get workerEngine => _isolate?.engine;

  /// Lays out [module] on the layout engine. Throws [LayoutException] on
  /// any failure in the pipeline.
  ///
  /// The ELK input is built, encoded and keyed, and the result parsed,
  /// where the service's [ElkLayoutPrep] says: on desktop on another
  /// isolate for any scope large enough to matter, so a 100,000-cell scope
  /// costs the calling isolate a few milliseconds a frame rather than
  /// seconds in one piece. The solve itself, the multi-second cost for a
  /// large scope, runs in-process on the injected [_solverFactory] solver
  /// (tests), or on a dedicated background isolate (production), so it
  /// never blocks the UI isolate. The provider stays in its loading state
  /// while the isolate works, so the canvas can paint a live progress
  /// indicator. [cancelInFlightLayout] abandons the call at any of these
  /// steps.
  ///
  /// Cells whose type has an entry in [symbols] are laid out in their custom
  /// symbol's shape (see [buildElkInput]); that changes the ELK input, and
  /// so the cache key, only for scopes that contain such a cell. The same
  /// holds for cell-library cells with supply pins in [liberty].
  ///
  /// With [only], the layout is of that part of the scope (a cone view; see
  /// [buildElkInput]). Such a layout is cheap to solve again, so it is kept
  /// in a small memory cache of its own ([maxConeCacheEntries]) and never
  /// on disk: cone views never evict a whole scope's layout from either
  /// cache, and the whole scope's layout survives any number of them.
  ///
  /// [fanout] decides which nets get summary boxes (see [buildElkInput]);
  /// the boxes come back as [NetlistLayout.fanoutSummaries].
  Future<NetlistLayout> layout(
    Module module, {
    CellSymbolGeometries symbols = CellSymbolGeometries.none,
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
    ElkSubgraph? only,
    FanoutSummaryOptions fanout = FanoutSummaryOptions.off,
  }) async {
    final call = Completer<void>();
    _calls.add(call);
    try {
      return await _layout(
        ElkInputRequest(
          module,
          symbols: symbols,
          liberty: liberty,
          only: only,
          fanout: fanout,
        ),
        call,
      );
    } finally {
      _calls.remove(call);
    }
  }

  /// The scope [scope] of [model] as the schematic draws it, with the cell
  /// libraries [liberty] ([SchematicGraphBuilder.scope]): the graph the
  /// canvas paints, and the module to hand to [layout].
  ///
  /// Built where the service's [ElkLayoutPrep] says: for any scope large
  /// enough to matter, in steps with frames between them, on desktop and
  /// on web alike. [cancelInFlightLayout] abandons it as it abandons
  /// [layout], with a [LayoutCancelledException], and it counts as a layout
  /// in flight ([hasLayoutInFlight]) while it runs.
  Future<SchematicScope> schematicScope(
    NetlistModel model,
    Module scope, {
    LibertyCellSymbols liberty = LibertyCellSymbols.none,
  }) async {
    final call = Completer<void>();
    _calls.add(call);
    try {
      return await _unlessAbandoned(
        _prep.schematicScope(
          model,
          scope,
          liberty: liberty,
          abandon: call.future,
        ),
        call,
      );
    } finally {
      _calls.remove(call);
    }
  }

  Future<NetlistLayout> _layout(
    ElkInputRequest request,
    Completer<void> call,
  ) async {
    final prepared = await _unlessAbandoned(
      _prep.prepare(request, abandon: call.future),
      call,
    );
    final key = prepared.cacheKey;
    // The engine's result, with every selector bank's cells placed: what
    // both caches hold, and what the disk cache's raw result becomes.
    Future<NetlistLayout> parse(String resultJson) => _unlessAbandoned(
      _prep.parse(
        resultJson,
        prepared.banks,
        fanouts: prepared.fanouts,
        abandon: call.future,
      ),
      call,
    );

    if (request.only != null) {
      final cone = _coneCache.remove(key);
      if (cone != null) {
        _coneCache[key] = cone;
        return cone;
      }
      final resultJson = await _solve(prepared.json);
      final layout = await parse(resultJson);
      _coneCache[key] = layout;
      while (_coneCache.length > maxConeCacheEntries) {
        _coneCache.remove(_coneCache.keys.first);
      }
      return layout;
    }

    final cached = _lookupMemCache(key);
    if (cached != null) return cached;

    final diskJson = await _diskCache?.read(key);
    if (call.isCompleted) throw const LayoutCancelledException();
    if (diskJson != null) {
      try {
        final fromDisk = await parse(diskJson);
        _storeMemCache(key, fromDisk, diskJson.length);
        return fromDisk;
      } on LayoutCancelledException {
        rethrow;
      } on Object {
        // Corrupt / stale cache entry — fall through and re-solve.
      }
    }

    final resultJson = await _solve(prepared.json);
    final layout = await parse(resultJson);
    _storeMemCache(key, layout, resultJson.length);
    // Fire-and-forget: persisting must not delay the first paint.
    unawaited(_diskCache?.write(key, resultJson) ?? Future<void>.value());
    return layout;
  }

  /// Lays out a cone view that crosses module boundaries: [input] is
  /// `buildElkConeLayoutInput`'s document, [parse] turns the engine's result
  /// into the layout (`parseElkConeLayout`). Kept in the cone views' memory
  /// cache, as [layout] keeps a cone of one scope, and abandoned by
  /// [cancelInFlightLayout] the same way.
  Future<NetlistLayout> layoutCone(
    Map<String, Object?> input,
    NetlistLayout Function(String resultJson) parse,
  ) async {
    final call = Completer<void>();
    _calls.add(call);
    try {
      final json = jsonEncode(input);
      final key = 'cone_${elkLayoutCacheKey(json)}';
      final cached = _coneCache.remove(key);
      if (cached != null) {
        _coneCache[key] = cached;
        return cached;
      }
      final resultJson = await _unlessAbandoned(_solve(json), call);
      final layout = parse(resultJson);
      _coneCache[key] = layout;
      while (_coneCache.length > maxConeCacheEntries) {
        _coneCache.remove(_coneCache.keys.first);
      }
      return layout;
    } finally {
      _calls.remove(call);
    }
  }

  /// One completer per [layout] call still running, completed by
  /// [cancelInFlightLayout] and [dispose] to abandon it.
  final Set<Completer<void>> _calls = <Completer<void>>{};

  /// What [Future.any] yields in [_unlessAbandoned] when the call was
  /// abandoned first.
  static const Object _abandoned = Object();

  /// [work]'s result, or [LayoutCancelledException] as soon as [call] is
  /// abandoned, whichever comes first. The [ElkLayoutPrep] is told through
  /// the same future, and stops its own work.
  Future<T> _unlessAbandoned<T>(Future<T> work, Completer<void> call) async {
    if (call.isCompleted) {
      // Already abandoned: whatever [work] ends with is not wanted, its
      // failure included.
      unawaited(work.then<void>((_) {}, onError: (Object _) {}));
      throw const LayoutCancelledException();
    }
    final first = await Future.any<Object?>(<Future<Object?>>[
      work,
      call.future.then((_) => _abandoned),
    ]);
    if (identical(first, _abandoned)) {
      unawaited(work.then<void>((_) {}, onError: (Object _) {}));
      throw const LayoutCancelledException();
    }
    return first as T;
  }

  /// Whether a [layout] call is running right now: building its input, on
  /// the worker (isolate, or Web Worker on web), or parsing its result; or a
  /// [schematicScope] call is building a scope's schematic.
  bool get hasLayoutInFlight =>
      _calls.isNotEmpty ||
      (kElkWebSolverAvailable
          ? elkWebLayoutInFlight
          : _inProcessJob != null || (_isolate?.hasInFlight ?? false));

  /// The progress of the solve in flight, as the engine reports it: `null`
  /// when nothing is in flight or before the engine's first report, and
  /// always `null` on a solver that reports none (a test's). The canvas's
  /// layout progress view listens to it.
  ValueListenable<LayoutProgress?> get progress => _progress;
  final ValueNotifier<LayoutProgress?> _progress =
      ValueNotifier<LayoutProgress?>(null);

  /// Counts solves, so a solve that ends after a newer one started leaves
  /// the newer one's [progress] alone.
  int _solveGeneration = 0;

  /// The in-process job of the [_solverFactory] seam, while one runs.
  ElkSolveJob? _inProcessJob;

  /// Abandons the layout in flight, if any: the user stopped it, or moved to
  /// a scope or view that does not need it. The abandoned [layout] call
  /// completes with a [LayoutCancelledException] at once, whether it was
  /// building its input, solving or parsing the result; the input build and
  /// the parse stop with it. The native engine stops at its next check, and
  /// its worker stays warm for the next layout; on web the Web Worker is
  /// terminated and the next call starts a fresh one. A no-op when nothing
  /// is in flight, so the warm worker survives ordinary navigation.
  void cancelInFlightLayout() {
    _abandonCalls();
    if (kElkWebSolverAvailable) {
      cancelElkOnWeb();
    } else {
      _inProcessJob?.cancel();
      _isolate?.cancelInFlight();
    }
  }

  void _abandonCalls() {
    for (final call in _calls) {
      if (!call.isCompleted) call.complete();
    }
  }

  /// Runs the solve for [inputJson] and returns the result JSON string,
  /// in-process against the injected solver (tests), on the worker
  /// isolate (desktop) or in the browser's Web Worker (web), publishing the
  /// engine's progress on [progress] while it runs.
  Future<String> _solve(String inputJson) async {
    final generation = ++_solveGeneration;
    void report(LayoutProgress p) {
      if (generation != _solveGeneration) return;
      _progress.value = monotonicLayoutProgress(_progress.value, p);
    }

    _progress.value = null;
    try {
      return await _solveWith(inputJson, report);
    } finally {
      if (generation == _solveGeneration) _progress.value = null;
    }
  }

  Future<String> _solveWith(
    String inputJson,
    void Function(LayoutProgress progress) onProgress,
  ) async {
    if (_solverFactory != null) {
      final solver = _solver ??= _solverFactory();
      if (solver is! ElkJobSolver) return solver.solve(inputJson);
      final job = _inProcessJob = solver.start(inputJson);
      try {
        return await driveElkSolveJob(job, onProgress: onProgress);
      } finally {
        if (identical(_inProcessJob, job)) _inProcessJob = null;
      }
    }
    // On web the elkrs port runs as WebAssembly in a Web Worker; there is no
    // `dart:ffi` and no `Isolate.spawn` there. Off web this is compiled out
    // (`kElkWebSolverAvailable` is a const `false`) and the solve runs on the
    // background isolate.
    if (kElkWebSolverAvailable) {
      return await solveElkOnWeb(inputJson, onProgress: onProgress);
    }
    final isolate = _isolate ??= _ElkLayoutIsolate();
    return await isolate.layout(inputJson, onProgress: onProgress);
  }

  /// Returns the cached layout for [key], promoting it to the LRU tail,
  /// or `null` when there is no entry.
  NetlistLayout? _lookupMemCache(String key) {
    final entry = _memCache.remove(key);
    if (entry == null) return null;
    _memCache[key] = entry;
    return entry.layout;
  }

  /// Stores [layout] under [key] with [approxBytes] as its size proxy,
  /// then evicts least-recently-used entries while either bound is
  /// exceeded. The just-stored entry is never evicted.
  void _storeMemCache(String key, NetlistLayout layout, int approxBytes) {
    final previous = _memCache.remove(key);
    if (previous != null) _memCacheBytes -= previous.approxBytes;
    _memCache[key] = _MemCacheEntry(layout: layout, approxBytes: approxBytes);
    _memCacheBytes += approxBytes;
    while (_memCache.length > 1 &&
        (_memCache.length > maxMemCacheEntries ||
            _memCacheBytes > maxMemCacheBytes)) {
      final oldest = _memCache.keys.first;
      final evicted = _memCache.remove(oldest);
      _memCacheBytes -= evicted!.approxBytes;
    }
  }

  /// Convenience: lays out the top module of [model], or `null` when
  /// no module is marked top.
  Future<NetlistLayout?> layoutTop(NetlistModel model) async {
    final top = model.topModule;
    if (top == null) return null;
    return await layout(top);
  }

  /// Disposes the in-process solver (tests) and tears down the layout
  /// isolate (production). Call when shutting down the app or to free the
  /// engine's memory.
  void dispose() {
    _abandonCalls();
    _inProcessJob?.cancel();
    _progress.value = null;
    _solver?.dispose();
    _solver = null;
    _isolate?.dispose();
    _isolate = null;
    _memCache.clear();
    _memCacheBytes = 0;
    _coneCache.clear();
  }
}

/// A dedicated long-lived background isolate that owns the layout engine
/// and services layout requests, so a large scope's multi-second solve never
/// blocks the UI isolate.
class _ElkLayoutIsolate {
  Isolate? _isolate;
  SendPort? _commands;
  ReceivePort? _errors;
  Future<void>? _ready;

  /// The engine the running worker announced, or `null` before it is ready.
  String? _engine;

  Future<void> ensureReady() => _ready ??= _start();

  /// The engine the ready worker runs, as it describes itself.
  String? get engine => _engine;

  Future<void> _start() async {
    final handshake = ReceivePort();
    // Spawn with `errorsAreFatal: false` and drain the error port: an
    // asynchronous error on the worker that does not touch the solve must
    // not tear the worker down mid-flight, which would leave every pending
    // `layout()` waiting forever.
    _errors = ReceivePort()..listen((_) {});
    try {
      _isolate = await Isolate.spawn(
        _elkIsolateEntry,
        handshake.sendPort,
        debugName: 'elk-layout',
        errorsAreFatal: false,
        onError: _errors!.sendPort,
      );
      _commands = await handshake.first as SendPort;
    } finally {
      handshake.close();
    }
    final reply = ReceivePort();
    _commands!.send(<String, Object?>{
      'type': 'init',
      'reply': reply.sendPort,
    });
    final result = await reply.first as Map<Object?, Object?>;
    reply.close();
    if (result['ok'] != true) {
      // The engine did not start: the worker is no use, and the next layout
      // tries again from a fresh one. The failure keeps its kind and file
      // (`engineUnavailable` for a library that will not load).
      dispose();
      throw layoutExceptionFromMessage(
        result,
        prefix: 'the layout worker did not start: ',
      );
    }
    _cooperative = result['cooperative'] == true;
    _engine = result['engine'] as String?;
  }

  /// What [Future.any] yields when the solve was abandoned first.
  static const Object _cancelled = Object();

  /// Whether the worker's engine stops on request (the native engine), so a
  /// cancel can keep the worker; a worker whose engine cannot is killed.
  bool _cooperative = false;

  /// Completer for the solve in flight; completed by [cancelInFlight] and
  /// [dispose].
  Completer<void>? _cancelInFlight;

  /// The worker's id for the solve in flight, for its `cancel` command.
  int? _inFlightId;
  int _nextId = 0;

  /// Whether a solve is running on the worker right now.
  bool get hasInFlight => _cancelInFlight != null;

  /// Runs one solve on the worker and returns its result JSON, passing the
  /// engine's progress reports to [onProgress] as they arrive.
  ///
  /// Two ways out besides a result: the worker reports an engine error, or
  /// [cancelInFlight] abandons the solve, which throws
  /// [LayoutCancelledException]. There is no time limit: the progress view
  /// shows the solve is moving, and the user can stop it or leave.
  Future<String> layout(
    String inputJson, {
    void Function(LayoutProgress progress)? onProgress,
  }) async {
    await ensureReady();
    final reply = ReceivePort();
    final progress = ReceivePort();
    final id = _nextId++;
    final cancel = _cancelInFlight = Completer<void>();
    _inFlightId = id;
    progress.listen((message) {
      final (phase, fraction) = message! as (int, double?);
      onProgress?.call(
        LayoutProgress(phase: LayoutPhase.values[phase], fraction: fraction),
      );
    });
    _commands!.send(<String, Object?>{
      'type': 'layout',
      'id': id,
      'input': inputJson,
      'reply': reply.sendPort,
      'progress': progress.sendPort,
    });
    try {
      final first = await Future.any<Object?>(<Future<Object?>>[
        reply.first,
        cancel.future.then((_) => _cancelled),
      ]);
      if (identical(first, _cancelled)) throw const LayoutCancelledException();
      final result = first! as Map<Object?, Object?>;
      if (result['cancelled'] == true) throw const LayoutCancelledException();
      if (result['ok'] != true) {
        // An engine's LayoutException crosses with its kind, message and
        // file; anything else arrives as text only.
        throw layoutExceptionFromMessage(result);
      }
      return result['result']! as String;
    } finally {
      reply.close();
      progress.close();
      if (identical(_cancelInFlight, cancel)) {
        _cancelInFlight = null;
        _inFlightId = null;
      }
    }
  }

  /// Abandons the solve in flight, if any: the pending [layout] call
  /// completes with a [LayoutCancelledException] at once. The native engine
  /// is told to stop, which it does within a pipeline step, and the worker
  /// stays warm. A worker whose engine cannot take a message mid-solve is
  /// killed instead. A no-op when idle, so the warm worker is kept.
  void cancelInFlight() {
    final cancel = _cancelInFlight;
    if (cancel == null) return;
    if (!_cooperative) {
      dispose();
      return;
    }
    _commands?.send(<String, Object?>{'type': 'cancel', 'id': _inFlightId});
    _cancelInFlight = null;
    _inFlightId = null;
    if (!cancel.isCompleted) cancel.complete();
  }

  void dispose() {
    final cancel = _cancelInFlight;
    _cancelInFlight = null;
    _inFlightId = null;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commands = null;
    _errors?.close();
    _errors = null;
    _ready = null;
    _cooperative = false;
    _engine = null;
  }
}

/// Entry point for the elk layout worker isolate. Owns one [ElkSolver],
/// opened by [createDefaultElkSolver] at `init`; services `init`, `layout`,
/// `cancel` and `dispose` commands, replying on each message's port. The
/// `init` reply carries the engine's description and whether it stops on
/// request, or, when the engine cannot be loaded, the
/// [LayoutFailureKind.engineUnavailable] failure naming the file.
///
/// A native solve runs as a job on the engine's own thread, so this isolate
/// stays free while it runs: it polls the job, forwards its progress to the
/// `layout` message's progress port, and passes a `cancel` for that job's id
/// on to the engine.
Future<void> _elkIsolateEntry(SendPort handshake) async {
  final commands = ReceivePort();
  handshake.send(commands.sendPort);
  ElkSolver? solver;
  final jobs = <int, ElkSolveJob>{};
  commands.listen((message) async {
    final command = message! as Map<Object?, Object?>;
    if (command['type'] == 'cancel') {
      jobs[command['id']]?.cancel();
      return;
    }
    final reply = command['reply']! as SendPort;
    try {
      switch (command['type']) {
        case 'init':
          final created = solver = createDefaultElkSolver();
          reply.send(<String, Object?>{
            'ok': true,
            'engine': created.engineDescription,
            'cooperative': created is ElkJobSolver,
          });
        case 'layout':
          final input = command['input']! as String;
          final engine = solver!;
          if (engine is! ElkJobSolver) {
            reply.send(<String, Object?>{
              'ok': true,
              'result': engine.solve(input),
            });
            return;
          }
          final id = command['id']! as int;
          final progress = command['progress'] as SendPort?;
          final job = jobs[id] = engine.start(input);
          try {
            final result = await driveElkSolveJob(
              job,
              onProgress: (p) => progress?.send((p.phase.index, p.fraction)),
            );
            reply.send(<String, Object?>{'ok': true, 'result': result});
          } finally {
            jobs.remove(id);
          }
        case 'dispose':
          for (final job in jobs.values) {
            job.cancel();
          }
          solver?.dispose();
          reply.send(<String, Object?>{'ok': true});
          commands.close();
      }
    } on LayoutCancelledException {
      reply.send(<String, Object?>{'ok': false, 'cancelled': true});
    } on LayoutException catch (e) {
      reply.send(layoutExceptionToMessage(e));
    } on Object catch (e) {
      reply.send(<String, Object?>{'ok': false, 'error': '$e'});
    }
  });
}

/// One entry in [ElkLayoutService]'s in-session LRU memory cache: the
/// parsed [layout] plus [approxBytes], the size proxy driving the byte
/// bound (the length of the result JSON the layout was parsed from).
class _MemCacheEntry {
  const _MemCacheEntry({required this.layout, required this.approxBytes});

  final NetlistLayout layout;
  final int approxBytes;
}
