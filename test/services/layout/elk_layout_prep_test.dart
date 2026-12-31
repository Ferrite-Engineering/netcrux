// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Where ElkLayoutService.layout builds a scope's ELK input and reads the
// engine's result. On a 100,000-cell scope each was seconds of work on the UI
// isolate, in one piece: the window froze after "Lay out anyway" and again
// when the finished layout arrived. These tests hold the off-isolate and the
// sliced kinds to the inline build's exact text, cache key and layout, and
// hold the service to doing that work off the calling isolate, and to
// abandoning it on Cancel.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';

import '../../helpers/elk_ffi_library_gate.dart';

/// A flat module of [n] inverters in series, `in` → u_0 → … → `out`.
Module _chain(int n) {
  final cells = <String, Object?>{
    for (var i = 0; i < n; i++)
      'u_$i': <String, Object?>{
        'hide_name': 0,
        'type': r'$not',
        'parameters': <String, Object?>{},
        'attributes': <String, Object?>{'src': 'chain.v:$i'},
        'port_directions': <String, Object?>{'A': 'input', 'Y': 'output'},
        'connections': <String, Object?>{
          'A': <Object>[2 + i],
          'Y': <Object>[3 + i],
        },
      },
  };
  final nets = <String, Object?>{
    for (var i = 0; i <= n; i++)
      'w_$i': <String, Object?>{
        'hide_name': 0,
        'bits': <Object>[2 + i],
        'attributes': <String, Object?>{},
      },
  };
  return NetlistModel.fromJson(<String, Object?>{
    'creator': 'Yosys test',
    'modules': <String, Object?>{
      'chain': <String, Object?>{
        'attributes': const <String, Object?>{'top': '1'},
        'ports': <String, Object?>{
          'in': const <String, Object?>{
            'direction': 'input',
            'bits': <Object>[2],
          },
          'out': <String, Object?>{
            'direction': 'output',
            'bits': <Object>[2 + n],
          },
        },
        'cells': cells,
        'netnames': nets,
      },
    },
  }).modules['chain']!;
}

/// The Yosys-elaborated wide case statement, whose comparators fold into a
/// selector bank (`test/fixtures/netlist/case_decoder/captured/`).
Module _caseDecoder() {
  final model = NetlistModel.fromJson(
    jsonDecode(
          File(
            'test/fixtures/netlist/case_decoder/captured/'
            'case_decoder.netlist.json',
          ).readAsStringSync(),
        )
        as Map<String, Object?>,
  );
  return schematicScopeModule(model, model.modules['case_decoder']!);
}

/// Places every node of the input in a row, each port on its node's
/// border, and routes every edge as a straight section: a result of the
/// engine's shape, computed from the input alone. Counts its solves.
class _PlacingSolver implements ElkSolver {
  int solves = 0;

  @override
  String get engineDescription => 'placing';

  @override
  String solve(String inputJson) {
    solves++;
    final input = jsonDecode(inputJson) as Map<String, Object?>;
    final children = input['children']! as List<Object?>;
    final nodes = <Map<String, Object?>>[];
    for (var i = 0; i < children.length; i++) {
      final child = children[i]! as Map<String, Object?>;
      final ports = (child['ports'] as List<Object?>?) ?? const <Object?>[];
      nodes.add(<String, Object?>{
        'id': child['id'],
        'x': 100.0 * i,
        'y': 10.0 * (i % 7),
        'width': child['width'],
        'height': child['height'],
        'ports': <Map<String, Object?>>[
          for (var k = 0; k < ports.length; k++)
            <String, Object?>{
              'id': (ports[k]! as Map<String, Object?>)['id'],
              'x': k.isEven ? -4.0 : 80.0,
              'y': 4.0 * k,
              'width': 4.0,
              'height': 4.0,
            },
        ],
      });
    }
    final edges = input['edges']! as List<Object?>;
    return jsonEncode(<String, Object?>{
      'id': 'root',
      'x': 0.0,
      'y': 0.0,
      'width': 100.0 * children.length,
      'height': 400.0,
      'children': nodes,
      'edges': <Map<String, Object?>>[
        for (var i = 0; i < edges.length; i++)
          <String, Object?>{
            'id': (edges[i]! as Map<String, Object?>)['id'],
            'sections': <Map<String, Object?>>[
              <String, Object?>{
                'startPoint': <String, Object?>{'x': 1.0 * i, 'y': 2.0},
                'bendPoints': <Map<String, Object?>>[
                  <String, Object?>{'x': 1.0 * i + 0.5, 'y': 3.0},
                ],
                'endPoint': <String, Object?>{'x': 1.0 * i + 1, 'y': 4.0},
              },
            ],
          },
      ],
    });
  }

  @override
  void dispose() {}
}

/// A disk cache that remembers what was written under which key.
class _MapDiskCache implements LayoutDiskCache {
  final Map<String, String> entries = <String, String>{};

  @override
  Future<String?> read(String key) async => entries[key];

  @override
  Future<void> write(String key, String value) async => entries[key] = value;
}

/// The off-isolate kind with no size threshold, so even a small module
/// goes to another isolate.
const _offIsolate = ElkLayoutPrep.offIsolate(
  inlineBelow: 0,
  parseInlineBelow: 0,
);

void main() {
  setUp(() {
    ElkLayoutWorkCounts.inputBuilds = 0;
    ElkLayoutWorkCounts.resultParses = 0;
  });

  // Expected values come from the inline build, the code path every cache
  // key and golden was recorded with.
  for (final (name, module) in <(String, Module Function())>[
    ('a 2,500-cell chain', () => _chain(2500)),
    ('the case decoder, with a selector bank', _caseDecoder),
  ]) {
    group('ElkLayoutPrep on $name', () {
      late Module scope;
      late PreparedElkInput inline;
      setUpAll(() {
        scope = module();
        inline = prepareElkInput(ElkInputRequest(scope));
      });

      void expectSameInput(PreparedElkInput actual) {
        expect(actual.json, inline.json);
        expect(actual.cacheKey, inline.cacheKey);
        expect(actual.cacheKey, elkLayoutCacheKey(inline.json));
        expect(
          actual.banks.map((b) => b.selectPortId),
          inline.banks.map((b) => b.selectPortId),
        );
        expect(
          actual.banks.map((b) => b.cells.map((c) => c.id).toList()),
          inline.banks.map((b) => b.cells.map((c) => c.id).toList()),
        );
      }

      test('off the calling isolate: the same text, key and banks', () async {
        expectSameInput(await _offIsolate.prepare(ElkInputRequest(scope)));
      });

      test('in slices: the same text, key and banks', () async {
        // A zero budget pauses after every list element and hash slice.
        const sliced = ElkLayoutPrep.sliced(budget: Duration.zero);
        expectSameInput(await sliced.prepare(ElkInputRequest(scope)));
      });

      test('the result reads to the same layout every way', () async {
        final result = _PlacingSolver().solve(inline.json);
        final expected = parseElkLayout(result, inline.banks);
        expect(await _offIsolate.parse(result, inline.banks), expected);
        expect(
          await const ElkLayoutPrep.sliced(
            budget: Duration.zero,
          ).parse(result, inline.banks),
          expected,
        );
        expect(
          await const ElkLayoutPrep.inline().parse(result, inline.banks),
          expected,
        );
      });
    });
  }

  group('ElkLayoutPrep: where the work runs', () {
    test('off the calling isolate, nothing is built or parsed here', () async {
      final scope = _chain(2500);
      final prepared = await _offIsolate.prepare(ElkInputRequest(scope));
      await _offIsolate.parse(
        _PlacingSolver().solve(prepared.json),
        prepared.banks,
      );
      expect(ElkLayoutWorkCounts.inputBuilds, 0);
      expect(ElkLayoutWorkCounts.resultParses, 0);
      // The counters do count here: the inline kind moves them.
      await const ElkLayoutPrep.inline().prepare(ElkInputRequest(scope));
      expect(ElkLayoutWorkCounts.inputBuilds, 1);
    });

    test('a module below the threshold is built here', () async {
      await const ElkLayoutPrep.offIsolate().prepare(
        ElkInputRequest(_chain(50)),
      );
      expect(ElkLayoutWorkCounts.inputBuilds, 1);
    });

    test('a cone view input is built here, however large the scope', () async {
      final scope = _chain(2500);
      await _offIsolate.prepare(
        ElkInputRequest(
          scope,
          only: const ElkSubgraph(
            cellIds: <String>{'u_0', 'u_1'},
            boundaryPortIds: <String>{},
            edgeIds: <String>{},
          ),
        ),
      );
      expect(ElkLayoutWorkCounts.inputBuilds, 1);
    });

    test('an abandoned build stops with LayoutCancelledException', () async {
      final abandon = Completer<void>();
      final pending = _offIsolate.prepare(
        ElkInputRequest(_chain(20000)),
        abandon: abandon.future,
      );
      abandon.complete();
      await expectLater(pending, throwsA(isA<LayoutCancelledException>()));
    });

    test('an abandoned parse stops with LayoutCancelledException', () async {
      final prepared = prepareElkInput(ElkInputRequest(_chain(2500)));
      final abandon = Completer<void>();
      final pending = _offIsolate.parse(
        _PlacingSolver().solve(prepared.json),
        prepared.banks,
        abandon: abandon.future,
      );
      abandon.complete();
      await expectLater(pending, throwsA(isA<LayoutCancelledException>()));
    });

    test('a result that is not an object fails as it does inline', () async {
      await expectLater(
        _offIsolate.parse('[1, 2, 3]', const []),
        throwsA(
          isA<LayoutException>().having(
            (e) => e.message,
            'message',
            'the layout engine returned a non-object layout result',
          ),
        ),
      );
    });

    test('a result that is not JSON fails as a LayoutException', () async {
      await expectLater(
        _offIsolate.parse('{ not json', const []),
        throwsA(
          isA<LayoutException>().having(
            (e) => e.message,
            'message',
            startsWith('the layout result could not be read: '),
          ),
        ),
      );
    });
  });

  group('ElkLayoutService off the calling isolate', () {
    test('layout() builds no input and parses no result on the calling '
        'isolate, and lays out what the inline service does', () async {
      final scope = _chain(2500);
      final inline = ElkLayoutService(solverFactory: _PlacingSolver.new);
      addTearDown(inline.dispose);
      final expected = await inline.layout(scope);
      ElkLayoutWorkCounts.inputBuilds = 0;
      ElkLayoutWorkCounts.resultParses = 0;

      final service = ElkLayoutService(
        solverFactory: _PlacingSolver.new,
        prep: _offIsolate,
      );
      addTearDown(service.dispose);
      final layout = await service.layout(scope);
      expect(ElkLayoutWorkCounts.inputBuilds, 0);
      expect(ElkLayoutWorkCounts.resultParses, 0);
      expect(layout, expected);
    });

    test('a whole scope is cached under the inline build key', () async {
      final scope = _chain(2500);
      final disk = _MapDiskCache();
      final service = ElkLayoutService(
        solverFactory: _PlacingSolver.new,
        diskCache: disk,
        prep: _offIsolate,
      );
      addTearDown(service.dispose);
      await service.layout(scope);
      await pumpEventQueue();
      expect(disk.entries.keys, <String>[
        elkLayoutCacheKey(prepareElkInput(ElkInputRequest(scope)).json),
      ]);
    });

    test('Cancel while the input is built abandons layout() at once, and '
        'nothing is solved', () async {
      final solver = _PlacingSolver();
      final service = ElkLayoutService(
        solverFactory: () => solver,
        prep: _offIsolate,
      );
      addTearDown(service.dispose);
      final pending = service.layout(_chain(20000));
      // Let the module start crossing to the worker.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(service.hasLayoutInFlight, isTrue);
      final cancelled = Stopwatch()..start();
      service.cancelInFlightLayout();
      await expectLater(pending, throwsA(isA<LayoutCancelledException>()));
      expect(cancelled.elapsed, lessThan(const Duration(milliseconds: 500)));
      expect(service.hasLayoutInFlight, isFalse);
      expect(solver.solves, 0);
    });

    test('the production default builds a large scope off the calling '
        'isolate', () async {
      if (!requireElkFfiLibrary()) return;
      final service = ElkLayoutService();
      addTearDown(service.dispose);
      // 1,100 cells and 1,101 nets: over the off-isolate threshold.
      final layout = await service.layout(_chain(1100));
      expect(layout.nodes, hasLength(1102));
      expect(ElkLayoutWorkCounts.inputBuilds, 0);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  test('a Cancel right after layout() is called abandons it before the '
      'solve, on the inline path too', () async {
    final solver = _PlacingSolver();
    final service = ElkLayoutService(solverFactory: () => solver);
    addTearDown(service.dispose);
    final pending = service.layout(_chain(10));
    service.cancelInFlightLayout();
    await expectLater(pending, throwsA(isA<LayoutCancelledException>()));
    expect(solver.solves, 0);
    expect(service.hasLayoutInFlight, isFalse);
    // The next layout runs as usual.
    expect((await service.layout(_chain(10))).nodes, hasLength(12));
  });
}
