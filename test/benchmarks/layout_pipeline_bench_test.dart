// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/features/viewer/services/schematic_scene_index.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/selector_bank.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';
import 'package:netcrux/services/yosys/streaming_yosys_json_reader.dart';

import '../helpers/flattened_scope.dart';

/// The calling-isolate cost of laying out the committed `grid_100k` design
/// (100,000 cells, one flat scope): each step of the path "Lay out anyway"
/// starts, timed on its own, the longest stretch the calling isolate's
/// event loop was blocked while each step ran where `ElkLayoutPrep` runs it
/// (the scope's schematic included), and while `ElkLayoutService.layout`
/// ran with an instant solver. Rows go to `build/perf/layout_pipeline.jsonl`
/// (gitignored) and to stdout.
///
/// Gated behind `--dart-define=RUN_BENCHMARKS=true`.
void main() {
  const runBenchmarks = bool.fromEnvironment('RUN_BENCHMARKS');

  test(
    'calling-isolate cost of laying out a 100,000-cell scope',
    () async {
      final rows = <Map<String, Object?>>[];
      void record(Map<String, Object?> row) {
        rows.add(row);
        // Emitting bench progress to stdout is the point of this job.
        // ignore: avoid_print
        print('pipeline: $row');
      }

      final model = _load('grid_100k');
      final node = HierarchyNode.rootOf(model)!;
      final module = node.resolve(model)!;

      int time(void Function() step) {
        final stopwatch = Stopwatch()..start();
        step();
        return stopwatch.elapsedMilliseconds;
      }

      late final SchematicGraph graph;
      final graphMs = time(
        () => graph = const SchematicGraphBuilder().build(model, node),
      );
      late final Module patched;
      final patchMs = time(
        () => patched = schematicScopeModule(model, module),
      );
      // The input's build, encode and key in slices between frames (web): the
      // longest stretch the calling isolate's event loop is blocked, the
      // number the input build's steps are held to. Run first, while the
      // heap holds little but the model, so a pause of the garbage collector
      // over the later rows' large strings and maps is not read as the
      // build's (the whole layout() rows below also hold the result's JSON
      // decode, which cannot be paused on the web, where it is the browser's
      // JSON.parse). The scope's net edges are enumerated once per module,
      // by run 0: later runs and the `buildInputMs` below start from them.
      for (var run = 0; run < 3; run++) {
        final stopwatch = Stopwatch()..start();
        final prepareBlockedMs = await _longestBlock(
          () => const ElkLayoutPrep.sliced().prepare(ElkInputRequest(patched)),
        );
        record(<String, Object?>{
          'path': 'slicedPrepare',
          'run': run,
          'prepareWallMs': stopwatch.elapsedMilliseconds,
          'prepareBlockedMs': prepareBlockedMs,
        });
      }

      late final Map<String, Object?> input;
      late final List<SelectorBank> banks;
      final buildMs = time(() {
        final built = buildElkLayoutInput(patched);
        input = built.input;
        banks = built.banks;
      });
      late final String inputJson;
      final encodeMs = time(() => inputJson = jsonEncode(input));
      final hashMs = time(() => _fnv1a32(inputJson));
      // The engine's input for this scope, for profiling the native solve
      // and its cancel on its own (`--dart-define=ELK_INPUT_OUT=<path>`).
      const inputOut = String.fromEnvironment('ELK_INPUT_OUT');
      if (inputOut.isNotEmpty) File(inputOut).writeAsStringSync(inputJson);

      // What sending the module to another isolate costs the sender: a
      // trivial Isolate.run, then one that captures the module.
      Future<int> isolateMs(Future<Object?> Function() run) async {
        final stopwatch = Stopwatch()..start();
        await run();
        return stopwatch.elapsedMilliseconds;
      }

      await isolateMs(_runEmpty);
      final emptyRunMs = await isolateMs(_runEmpty);
      final moduleRunMs = await isolateMs(() => _sendModule(patched));
      final copyBlockedMs = await _longestBlock(() => _sendModule(patched));
      final stringBlockedMs = await _longestBlock(
        () => _sendString(inputJson),
      );

      // A result of the size the engine returns for this scope: the
      // deterministic placement of the shared fixture helper, as ELK JSON.
      final laidOut = placeAndRoute(graph);
      final resultJson = jsonEncode(laidOut.layout.toJson());
      late final Object? decoded;
      final decodeMs = time(() => decoded = jsonDecode(resultJson));
      late final NetlistLayout parsed;
      final fromJsonMs = time(
        () => parsed = NetlistLayout.fromJson(decoded! as Map<String, Object?>),
      );
      final expandMs = time(() => expandSelectorBanks(parsed, banks));

      record(<String, Object?>{
        'path': 'steps',
        'cells': patched.cells.length,
        'inputBytes': inputJson.length,
        'resultBytes': resultJson.length,
        'graphMs': graphMs,
        'scopeModuleMs': patchMs,
        'buildInputMs': buildMs,
        'encodeMs': encodeMs,
        'hashMs': hashMs,
        'decodeResultMs': decodeMs,
        'fromJsonMs': fromJsonMs,
        'expandBanksMs': expandMs,
        'isolateRunEmptyMs': emptyRunMs,
        'isolateRunWithModuleMs': moduleRunMs,
        'moduleCopyBlockedMs': copyBlockedMs,
        'inputStringCopyBlockedMs': stringBlockedMs,
      });

      // Controls for the blocked-time figures below: the same timer over an
      // idle stretch (scheduler noise on this machine), and over another
      // isolate that only allocates as much as a parse does and shares
      // nothing back (pauses from the garbage collector the isolates of
      // one group share).
      final idleBlockedMs = await _longestBlock(
        () => Future<void>.delayed(const Duration(seconds: 3)),
      );
      final workerAllocBlockedMs = await _longestBlock(
        () => _decodeElsewhere(resultJson),
      );
      record(<String, Object?>{
        'path': 'controls',
        'idleBlockedMs': idleBlockedMs,
        'workerDecodeBlockedMs': workerAllocBlockedMs,
      });

      // Each step of the off-isolate prep on its own: the scope's schematic
      // (the graph step above, `graphMs`, built where the input is), the
      // input and the parse.
      for (var run = 0; run < 2; run++) {
        const prep = ElkLayoutPrep.offIsolate();
        final schematicBlockedMs = await _longestBlock(
          () => prep.schematicScope(model, module),
        );
        final prepareBlockedMs = await _longestBlock(
          () => prep.prepare(ElkInputRequest(patched)),
        );
        final parseBlockedMs = await _longestBlock(
          () => prep.parse(resultJson, banks),
        );
        record(<String, Object?>{
          'path': 'offIsolateSteps',
          'run': run,
          'schematicBlockedMs': schematicBlockedMs,
          'prepareBlockedMs': prepareBlockedMs,
          'parseBlockedMs': parseBlockedMs,
        });
      }

      // The scope's schematic in steps between frames (web).
      for (var run = 0; run < 2; run++) {
        final stopwatch = Stopwatch()..start();
        final schematicBlockedMs = await _longestBlock(
          () => const ElkLayoutPrep.sliced().schematicScope(model, module),
        );
        record(<String, Object?>{
          'path': 'slicedSteps',
          'run': run,
          'schematicWallMs': stopwatch.elapsedMilliseconds,
          'schematicBlockedMs': schematicBlockedMs,
        });
      }

      // The whole of layout(), with a solver that answers at once: what the
      // calling isolate is kept from doing while it runs, for each place the
      // input can be built and the result parsed.
      for (final (name, prep) in <(String, ElkLayoutPrep)>[
        ('inline', const ElkLayoutPrep.inline()),
        ('offIsolate', const ElkLayoutPrep.offIsolate()),
        ('sliced', const ElkLayoutPrep.sliced()),
      ]) {
        for (var run = 0; run < 3; run++) {
          final service = ElkLayoutService(
            solverFactory: () => _InstantSolver(resultJson),
            prep: prep,
          );
          final stopwatch = Stopwatch()..start();
          final blockedMs = await _longestBlock(
            () => service.layout(patched),
          );
          record(<String, Object?>{
            'path': 'layout',
            'prep': name,
            'run': run,
            'wallMs': stopwatch.elapsedMilliseconds,
            'longestBlockedMs': blockedMs,
          });
          service.dispose();
        }
      }

      final outDir = Directory('build/perf')..createSync(recursive: true);
      File('${outDir.path}/layout_pipeline.jsonl').writeAsStringSync(
        '${rows.map(jsonEncode).join('\n')}\n',
        mode: FileMode.append,
      );
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: runBenchmarks ? false : 'set --dart-define=RUN_BENCHMARKS=true',
  );

  testWidgets(
    'first frame of a 100,000-cell scope against the frames after it',
    (tester) async {
      final laidOut = flattenedGrid100k();
      // As the laid-out graph provider does before the canvas sees a graph.
      await tester.runAsync(() => SchematicSceneIndex.warm(laidOut));
      final rows = <Map<String, Object?>>[];
      for (final (band, zoom) in <(String, double)>[
        ('detail', 1),
        ('overview', 0.05),
      ]) {
        final sink = RecordingRenderStatsSink();
        Future<int> pumpAt(double dx, LaidOutGraph graph) async {
          final stopwatch = Stopwatch()..start();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 800,
                  child: SchematicCanvas(
                    laidOut: graph,
                    transform: ViewportTransform(
                      zoom: zoom,
                      offset: Offset(-8000 * zoom - dx, -9000 * zoom),
                    ),
                    statsSink: sink,
                    theme: ThemeData.light(useMaterial3: true),
                  ),
                ),
              ),
            ),
          );
          return stopwatch.elapsedMilliseconds;
        }

        // Twice, each time with a fresh graph identity so the first frame
        // pays every per-graph cost again, as a newly laid-out scope does.
        // The first round also pays the test VM's compile of the paint
        // paths, which a release build never does; the second is the one
        // to read.
        final firsts = <(int, double, int)>[];
        for (var round = 0; round < 2; round++) {
          final fresh = LaidOutGraph(
            graph: laidOut.graph,
            layout: laidOut.layout,
          );
          final warmBlockedMs = await tester.runAsync(
            () => _longestBlock(() => SchematicSceneIndex.warm(fresh)),
          );
          // The app and an empty canvas first, so the frame timed next pays
          // only for the graph.
          await pumpAt(0, LaidOutGraph.empty);
          await pumpAt(0, LaidOutGraph.empty);
          sink.samples.clear();
          final firstMs = await pumpAt(0, fresh);
          firsts.add((
            firstMs,
            sink.samples.first.paintMicroseconds / 1000,
            warmBlockedMs!,
          ));
          if (round == 1) {
            final later = <int>[
              for (var i = 1; i <= 10; i++) await pumpAt(i * 1.0, fresh),
            ]..sort();
            rows.add(<String, Object?>{
              'path': 'firstFrame',
              'band': band,
              'firstFrameColdMs': firsts[0].$1,
              'firstFrameMs': firsts[1].$1,
              'firstPaintMs': firsts[1].$2.toStringAsFixed(1),
              'sceneWarmBlockedMs': firsts[1].$3,
              'laterFrameMedianMs': later[later.length ~/ 2],
            });
          }
        }
        // Emitting bench progress to stdout is the point of this job.
        // ignore: avoid_print
        print('pipeline: ${rows.last}');
      }
      final outDir = Directory('build/perf')..createSync(recursive: true);
      File('${outDir.path}/layout_pipeline.jsonl').writeAsStringSync(
        '${rows.map(jsonEncode).join('\n')}\n',
        mode: FileMode.append,
      );
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: !runBenchmarks,
  );
}

/// Runs [work] and returns the longest stretch, in milliseconds, during
/// which this isolate's event loop could not run a 1 ms periodic timer:
/// what a frame on this isolate would have waited for.
Future<int> _longestBlock(Future<Object?> Function() work) async {
  var longest = 0;
  final clock = Stopwatch()..start();
  var last = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = clock.elapsedMilliseconds;
    if (now - last > longest) longest = now - last;
    last = now;
  });
  // The synchronous part of starting [work] counts too.
  last = clock.elapsedMilliseconds;
  final started = work();
  final syncMs = clock.elapsedMilliseconds - last;
  await started;
  final tail = clock.elapsedMilliseconds - last;
  timer.cancel();
  if (syncMs > longest) longest = syncMs;
  if (tail > longest && longest == 0) longest = tail;
  return longest;
}

// Top-level, so each closure captures only its argument: a closure inside
// the test body would carry every variable the body's closures share.
Future<int> _runEmpty() => Isolate.run(() => 0);

Future<int> _sendModule(Module module) =>
    Isolate.run(() => module.cells.length);

Future<int> _sendString(String text) => Isolate.run(() => text.length);

Future<int> _decodeElsewhere(String text) =>
    Isolate.run(() => (jsonDecode(text) as Map<String, Object?>).length);

int _fnv1a32(String input) {
  var hash = 0x811c9dc5;
  for (final code in input.codeUnits) {
    hash ^= code & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
    hash ^= (code >> 8) & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

class _InstantSolver implements ElkSolver {
  _InstantSolver(this.result);

  final String result;

  @override
  String solve(String inputJson) => result;

  @override
  String get engineDescription => 'instant';

  @override
  void dispose() {}
}

NetlistModel _load(String name) {
  final file = File(
    'test/fixtures/netlist/$name/generated/$name.netlist.json.gz',
  );
  return const StreamingYosysJsonReader().parse(
    utf8.decode(gzip.decode(file.readAsBytesSync())),
  );
}
