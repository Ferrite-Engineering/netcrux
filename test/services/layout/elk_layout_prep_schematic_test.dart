// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Where a scope's schematic is built after "Lay out anyway": a 100,000-cell
// scope's graph was a few hundred milliseconds of work on the UI isolate, in
// one piece, before the layout input was built off it (netcrux#97). It is
// now built in steps with the event loop free between them. These tests
// hold every way of building it to the graph and the laid-out module the
// builder gave before it was built in steps, character for character, hold
// a large scope to steps and a small one to one piece, and hold every kind
// to stopping when abandoned.

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/module.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';

import '../../helpers/schematic_scope_corpus.dart';

/// The SHA-256 of every scope's [schematicScopeText], in the order the
/// design lists its modules, as `SchematicGraphBuilder.build` and
/// `schematicScopeModule` gave them before either was written as steps
/// (netcrux b3e9a1c). With the number of scopes and the text's length, so a
/// mismatch says how far off it is.
const Map<String, (int, int, String)> _recorded = <String, (int, int, String)>{
  'a hand-built design': (
    2,
    3965,
    '9aa85ce1886fcc6a1f9ba4c2639b9f12548774f3263ed64c265fbdd752601cfc',
  ),
  'the fsm': (
    1,
    3998,
    '7d45ffc7a488ddc3a99cb5d9129ce5475a25b487cd7e4972415684e4cfff0c6a',
  ),
  'the 4-bit adder': (
    1,
    5253,
    '46fb1b301019bc6d3e09f664180d330c190fbe30bd8969fb221dfb9111b2670a',
  ),
  'the case decoder': (
    1,
    141216,
    'f3630496f28cfeab335f387a527a3abfadb5983971daaa72881d22038c85469d',
  ),
  'serv on iCE40': (
    51,
    2260061,
    'a5567b5caeb03542a23d138931767355cb63323cd7d83de414a033687064e722',
  ),
  'picorv32': (
    1,
    3710258,
    'b86a49632864781c00770449ed0684bb712f9e3d614bc557d7a41f06f31ec901',
  ),
  'sky130 adder4, with its cell library': (
    3,
    13677,
    'f674d492130786e4c1263f437d230049a261cb6a1138534658bdde455926eab6',
  ),
  'sky130 cdc_capture, with its cell library': (
    18,
    86484,
    '89dd4012fe11927754e6e76d415e2c2e2922a858cba9420e6b21f6be19b39bc2',
  ),
};

/// The desktop kind with no size threshold and a zero budget: even a small
/// scope is built in steps, with a pause after every one.
const _desktopSteps = ElkLayoutPrep.offIsolate(
  inlineBelow: 0,
  sliceBudget: Duration.zero,
);

/// The web kind with a zero budget: a pause after every step.
const _webSteps = ElkLayoutPrep.sliced(budget: Duration.zero);

/// A flat design of [n] inverters in series, `in` → u_0 → … → `out`.
NetlistModel _chain(int n) => NetlistModel.fromJson(<String, Object?>{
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
      'cells': <String, Object?>{
        for (var i = 0; i < n; i++)
          'u_$i': <String, Object?>{
            'hide_name': 0,
            'type': r'$not',
            'parameters': const <String, Object?>{},
            'attributes': const <String, Object?>{},
            'port_directions': const <String, Object?>{
              'A': 'input',
              'Y': 'output',
            },
            'connections': <String, Object?>{
              'A': <Object>[2 + i],
              'Y': <Object>[3 + i],
            },
          },
      },
      'netnames': <String, Object?>{
        for (var i = 0; i <= n; i++)
          'w_$i': <String, Object?>{
            'hide_name': 0,
            'bits': <Object>[2 + i],
            'attributes': const <String, Object?>{},
          },
      },
    },
  },
});

/// How many turns the event loop took while [work] ran: zero when it ran
/// in one piece.
Future<(T, int)> _countingTurns<T>(Future<T> Function() work) async {
  var turns = 0;
  var done = false;
  void tick() {
    if (done) return;
    turns++;
    Timer.run(tick);
  }

  Timer.run(tick);
  final result = await work();
  done = true;
  return (result, turns);
}

void main() {
  for (final design in schematicCorpus()) {
    group('the schematic of ${design.name}', () {
      final (scopeCount, length, digest) = _recorded[design.name]!;

      void expectRecorded(List<SchematicScope> built) {
        final scopes = design.scopes.toList();
        expect(built, hasLength(scopes.length));
        expect(scopes, hasLength(scopeCount));
        final text = StringBuffer();
        for (var i = 0; i < scopes.length; i++) {
          text.write(
            schematicScopeText(
              built[i].graph,
              built[i].module,
              liberty: design.liberty,
            ),
          );
        }
        final all = text.toString();
        expect(all.length, length);
        expect('${sha256.convert(utf8.encode(all))}', digest);
      }

      test('build() gives the recorded graph and module', () {
        expectRecorded(<SchematicScope>[
          for (final module in design.scopes)
            SchematicScope(
              graph: SchematicGraphBuilder(
                liberty: design.liberty,
              ).build(design.model, SchematicCorpusDesign.nodeOf(module)),
              module: schematicScopeModule(
                design.model,
                module,
                liberty: design.liberty,
              ),
            ),
        ]);
      });

      for (final (way, prep) in <(String, ElkLayoutPrep)>[
        ('in one piece', const ElkLayoutPrep.inline()),
        ('in steps, as on desktop', _desktopSteps),
        ('in steps, as on web', _webSteps),
      ]) {
        test('built $way: the recorded graph and module', () async {
          expectRecorded(<SchematicScope>[
            for (final module in design.scopes)
              await prep.schematicScope(
                design.model,
                module,
                liberty: design.liberty,
              ),
          ]);
        });
      }
    });
  }

  test('the corpus draws a module of its own in some scope and the scope '
      'itself in another', () {
    // Both branches of every step of the module the schematic draws are
    // taken somewhere in the corpus the digests cover.
    var changed = 0;
    var unchanged = 0;
    for (final design in schematicCorpus()) {
      for (final module in design.scopes) {
        final drawn = schematicScopeModule(
          design.model,
          module,
          liberty: design.liberty,
        );
        identical(drawn, module) ? unchanged++ : changed++;
      }
    }
    expect(changed, greaterThan(0));
    expect(unchanged, greaterThan(0));
  });

  group('ElkLayoutPrep.schematicScope: where the work runs', () {
    late NetlistModel chain;
    late Module scope;
    setUpAll(() {
      chain = _chain(2500);
      scope = chain.modules['chain']!;
    });

    for (final (way, prep) in <(String, ElkLayoutPrep)>[
      (
        'on desktop',
        const ElkLayoutPrep.offIsolate(sliceBudget: Duration.zero),
      ),
      ('on web', _webSteps),
    ]) {
      test('$way, a large scope is built in steps with the event loop free '
          'between them', () async {
        final (built, turns) = await _countingTurns(
          () => prep.schematicScope(chain, scope),
        );
        expect(built.graph.cells, hasLength(2500));
        expect(built.graph.edges, hasLength(2501));
        // 2,500 cells and 2,501 nets at 512 a step are four or five steps
        // of each walk over them, and a zero budget pauses after each.
        expect(turns, greaterThanOrEqualTo(20));
      });
    }

    test('on desktop, a scope below the threshold is built in one piece, '
        'where it costs less than the pauses', () async {
      final small = _chain(50);
      final (built, turns) = await _countingTurns(
        () => const ElkLayoutPrep.offIsolate(
          sliceBudget: Duration.zero,
        ).schematicScope(small, small.modules['chain']!),
      );
      expect(built.graph.cells, hasLength(50));
      expect(turns, 0);
    });

    for (final (way, prep) in <(String, ElkLayoutPrep)>[
      ('on desktop', _desktopSteps),
      ('on web', _webSteps),
    ]) {
      test('abandoned $way, it stops with LayoutCancelledException', () async {
        final big = _chain(20000);
        final abandon = Completer<void>();
        final pending = prep.schematicScope(
          big,
          big.modules['chain']!,
          abandon: abandon.future,
        );
        abandon.complete();
        await expectLater(pending, throwsA(isA<LayoutCancelledException>()));
      });
    }
  });

  group('ElkLayoutService.schematicScope', () {
    test(
      'counts as a layout in flight, and Cancel abandons it at once',
      () async {
        final service = ElkLayoutService(prep: _desktopSteps);
        addTearDown(service.dispose);
        final big = _chain(20000);
        final pending = service.schematicScope(big, big.modules['chain']!);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        expect(service.hasLayoutInFlight, isTrue);
        final cancelled = Stopwatch()..start();
        service.cancelInFlightLayout();
        await expectLater(pending, throwsA(isA<LayoutCancelledException>()));
        expect(cancelled.elapsed, lessThan(const Duration(milliseconds: 500)));
        expect(service.hasLayoutInFlight, isFalse);
      },
    );

    test('gives what the builder gives, the scope itself as the module when '
        'nothing in it is hidden or added', () async {
      final service = ElkLayoutService(prep: _desktopSteps);
      addTearDown(service.dispose);
      final chain = _chain(300);
      final module = chain.modules['chain']!;
      final built = await service.schematicScope(chain, module);
      expect(
        built.graph,
        const SchematicGraphBuilder().build(
          chain,
          SchematicCorpusDesign.nodeOf(module),
        ),
      );
      expect(built.module, same(module));
    });
  });
}
