// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';
import 'package:netcrux/services/yosys/streaming_yosys_json_reader.dart';

import '../helpers/elk_ffi_library_gate.dart';

/// The native solve time of picorv32's core and the 100,000-cell
/// `grid_100k`, with summary boxes off (each high-fanout net unrouted, as
/// before) and at the default limit of 32, three runs each, the median
/// reported. Rows go to `build/perf/fanout_summary.jsonl` (gitignored) and
/// to stdout.
///
/// Gated behind `--dart-define=RUN_BENCHMARKS=true`.
void main() {
  const runBenchmarks = bool.fromEnvironment('RUN_BENCHMARKS');

  test(
    'solve time with and without summary boxes',
    () async {
      if (!requireElkFfiLibrary()) return;
      final rows = <Map<String, Object?>>[];
      for (final (name, module) in <(String, Module)>[
        ('picorv32', _picorv32()),
        ('grid_100k', _grid100k()),
      ]) {
        for (final (label, fanout) in <(String, FanoutSummaryOptions)>[
          ('off', FanoutSummaryOptions.off),
          ('limit32', const FanoutSummaryOptions()),
        ]) {
          final built = buildElkLayoutParts(module, fanout: fanout);
          final json = jsonEncode(built.input);
          final edges = (built.input['edges']! as List<Object?>).length;
          final times = <int>[];
          for (var run = 0; run < 3; run++) {
            final solver = NativeElkSolver.open();
            final watch = Stopwatch()..start();
            solver.solve(json);
            times.add(watch.elapsedMilliseconds);
            solver.dispose();
          }
          times.sort();
          final row = <String, Object?>{
            'scope': name,
            'fanout': label,
            'cells': module.cells.length,
            'elkEdges': edges,
            'stacks': built.fanouts.length,
            'boxes': built.fanouts.fold<int>(
              0,
              (sum, stack) => sum + stack.summaries.length,
            ),
            'solveMsMedian': times[1],
            'solveMs': times,
          };
          rows.add(row);
          // Emitting bench progress to stdout is the point of this job.
          // ignore: avoid_print
          print('fanout: $row');
        }
      }
      final outDir = Directory('build/perf')..createSync(recursive: true);
      File('${outDir.path}/fanout_summary.jsonl').writeAsStringSync(
        '${rows.map(jsonEncode).join('\n')}\n',
        mode: FileMode.append,
      );
    },
    timeout: const Timeout(Duration(minutes: 30)),
    skip: runBenchmarks ? false : 'set --dart-define=RUN_BENCHMARKS=true',
  );
}

Module _picorv32() {
  final model = NetlistModel.fromJson(
    jsonDecode(
          utf8.decode(
            gzip.decode(
              File(
                'test/fixtures/netlist/picorv32/captured/'
                'picorv32.netlist.json.gz',
              ).readAsBytesSync(),
            ),
          ),
        )
        as Map<String, Object?>,
  );
  return schematicScopeModule(model, model.modules['picorv32']!);
}

Module _grid100k() {
  final model = const StreamingYosysJsonReader().parse(
    utf8.decode(
      gzip.decode(
        File(
          'test/fixtures/netlist/grid_100k/generated/'
          'grid_100k.netlist.json.gz',
        ).readAsBytesSync(),
      ),
    ),
  );
  final node = HierarchyNode.rootOf(model)!;
  return schematicScopeModule(model, node.resolve(model)!);
}
