// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// `netcrux render`: the two doors give one document, the SVG reads back by
// its data-* attributes, a cone or an instance draws the part the app's cone
// view draws, --scope and targets in two scopes give their frames, --liberty
// reaches the fingerprint and Yosys, the body keeps its schema, and each
// refusal (an unknown target or scope, an unreadable library, nothing drawn,
// a path outside the root, an unwritable SVG, a missing layout library, a
// PNG) is said in the document.
//
// Expected names come from `spec/fixtures/counter.json` by hand: `top` has
// input ports `clk` and `a`, output `y`, the instance `u_inc` (module `inc`)
// driving net `n` from its pin `y`, and the register `q_reg` (`$dff`) whose
// `Q` drives `y`; `spare` connects to nothing.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crux_mcp/crux_mcp.dart';
import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/headless/render_command.dart';
import 'package:netcrux/services/layout/elk_ffi_library_io.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:path/path.dart' as p;

import '../helpers/elk_ffi_library_gate.dart';
import 'support/fake_elaborator.dart';
import 'support/json_schema_check.dart';

/// `spec/mcp/schemas/render.body.schema.json`.
final Map<String, Object?> renderBodySchema =
    jsonDecode(
          File(
            p.join('spec', 'mcp', 'schemas', 'render.body.schema.json'),
          ).readAsStringSync(),
        )
        as Map<String, Object?>;

/// A Yosys that elaborates every design into one netlist and keeps the
/// text of each request's first source, read while the run is on.
class _StubReadingElaborator extends FakeElaborator {
  _StubReadingElaborator(String jsonFile)
    : super(
        YosysRunSuccess(
          rawJson: File(jsonFile).readAsStringSync(),
          stdout: '',
          stderr: '',
        ),
      );

  final List<String> firstSourceText = <String>[];

  @override
  Future<YosysRunResult> run(
    YosysRunRequest request, {
    Duration? timeout,
    Future<void>? cancelSignal,
  }) {
    firstSourceText.add(File(request.sources.first.path).readAsStringSync());
    return super.run(request, timeout: timeout, cancelSignal: cancelSignal);
  }
}

/// One `<g>` of an SVG export, by its class and its three data attributes.
typedef SvgGroup = ({String kind, String path, String driver, String model});

/// Every named group of [svg], read by its attributes alone.
List<SvgGroup> readGroups(String svg) => <SvgGroup>[
  for (final m in RegExp(
    '<g class="(frame|cell|port|net)"[^>]*? data-path="([^"]*)" '
    'data-driver="([^"]*)" data-model="([^"]*)"',
  ).allMatches(svg))
    (
      kind: m[1]!,
      path: _unescape(m[2]!),
      driver: _unescape(m[3]!),
      model: _unescape(m[4]!),
    ),
];

String _unescape(String s) => s
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');

void main() {
  final counter = p.absolute('spec', 'fixtures', 'counter.json');
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('netcrux_render_');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  NetCruxCli cli({RenderSolverFactory? solver}) => NetCruxCli(
    telemetry: () => null,
    commands: solver == null
        ? null
        : <NetCommand>[
            ...openCoreNetCommands().where((c) => c.name != 'render'),
            RenderCommand(solver: solver),
          ],
  );

  Future<(int, String, String)> run(NetCruxCli cli, List<String> argv) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await cli.run(argv, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  Future<String> callText(
    NetCruxCli cli,
    String root,
    Map<String, Object?> arguments,
  ) async {
    final line = await cli
        .server(root: root)
        .handleLine(
          jsonEncode(<String, Object?>{
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': <String, Object?>{
              'name': 'render',
              'arguments': arguments,
            },
          }),
        );
    final result =
        (jsonDecode(line!) as Map<String, Object?>)['result']!
            as Map<String, Object?>;
    return ((result['content']! as List<Object?>).single!
            as Map<String, Object?>)['text']!
        as String;
  }

  List<String> codes(Map<String, Object?> doc) => <String>[
    for (final d in (doc['diagnostics']! as List<Object?>))
      (d! as Map<String, Object?>)['code']! as String,
  ];

  group('the whole top scope', () {
    test('reads back by its data-* attributes alone', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'counter.svg');
      final (code, out, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--json',
      ]);
      expect(code, 0);
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['outcome'], 'completed');
      final groups = readGroups(File(svg).readAsStringSync());
      List<SvgGroup> of(String kind) =>
          groups.where((g) => g.kind == kind).toList();
      expect(of('frame'), <SvgGroup>[
        (kind: 'frame', path: 'top', driver: '', model: 'top'),
      ]);
      expect(of('cell').toSet(), <SvgGroup>{
        (kind: 'cell', path: 'top.u_inc', driver: '', model: 'inc'),
        (kind: 'cell', path: 'top.q_reg', driver: '', model: r'$dff'),
      });
      expect(of('port').toSet(), <SvgGroup>{
        (kind: 'port', path: 'top.clk', driver: 'top.clk', model: 'top'),
        (kind: 'port', path: 'top.a', driver: 'top.a', model: 'top'),
        (kind: 'port', path: 'top.y', driver: 'top.q_reg.Q', model: 'top'),
      });
      // One group a net, every bit of a bus together; `spare` has no wire.
      expect(of('net'), hasLength(4));
      expect(of('net').toSet(), <SvgGroup>{
        (kind: 'net', path: 'top.a', driver: 'top.a', model: 'top'),
        (kind: 'net', path: 'top.n', driver: 'top.u_inc.y', model: 'top'),
        (kind: 'net', path: 'top.clk', driver: 'top.clk', model: 'top'),
        (kind: 'net', path: 'top.y', driver: 'top.q_reg.Q', model: 'top'),
      });
    });

    test('the body lists the file written, and the frame', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'nested', 'counter.svg');
      final (code, out, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--json',
      ]);
      expect(code, 0);
      final body =
          (jsonDecode(out) as Map<String, Object?>)['body']!
              as Map<String, Object?>;
      expect(body['files'], <Object?>[
        <String, Object?>{
          'path': svg,
          'format': 'svg',
          'bytes': File(svg).lengthSync(),
        },
      ]);
      expect(body['frames'], <Object?>[
        <String, Object?>{
          'scope': 'top',
          'module': 'top',
          'targets': <Object?>[
            <String, Object?>{'kind': 'scope', 'name': 'top'},
          ],
          'cells': 2,
          'ports': 3,
          'nets': 4,
        },
      ]);
      expect(jsonSchemaProblems(body, renderBodySchema), isEmpty);
      final envelope =
          jsonDecode(
                File(
                  p.join('spec', 'mcp', 'schemas', 'document.schema.json'),
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      expect(jsonSchemaProblems(jsonDecode(out), envelope), isEmpty);
    });

    test('a body of two frames keeps the schema too', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'two.svg');
      final (code, out, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--cone',
        'top.y',
        '--instance',
        r'top.u_inc.$add$inc.v:3$1',
        '--json',
      ]);
      expect(code, 0, reason: err);
      final body =
          (jsonDecode(out) as Map<String, Object?>)['body']!
              as Map<String, Object?>;
      expect(jsonSchemaProblems(body, renderBodySchema), isEmpty);
      // The schema refuses what the body must not hold.
      expect(
        jsonSchemaProblems(<String, Object?>{
          ...body,
          'files': <Object?>[
            <String, Object?>{'path': svg, 'format': 'png', 'bytes': 1},
          ],
        }, renderBodySchema),
        isNotEmpty,
      );
    });
  });

  // `test/fixtures/netlist/flatten_fanout/captured/flatten_fanout.netlist.json`
  // (see its PROVENANCE.md): the port `clk` drives the CLK pin of 11 `$dff`
  // cells and nothing else, so it has 11 sinks.
  group('high fan-out nets', () {
    final flatten = p.absolute(
      'test',
      'fixtures',
      'netlist',
      'flatten_fanout',
      'captured',
      'flatten_fanout.netlist.json',
    );
    final box = RegExp(
      r'<g class="fanout-summary" data-net="(\d+)" data-count="(\d+)">',
    );

    Future<String> render(List<String> extra) async {
      final svg = p.join(dir.path, 'fanout.svg');
      final (code, out, err) = await run(cli(), <String>[
        'render',
        flatten,
        '--svg',
        svg,
        ...extra,
        '--json',
      ]);
      expect(code, 0, reason: '$out$err');
      return File(svg).readAsStringSync();
    }

    test('a net above --fanout-limit draws its first sinks and boxes the '
        'rest, dashed', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = await render(<String>['--fanout-limit', '4']);
      final boxes = box.allMatches(svg).toList();
      // Grouped by cell type: the seven hidden sinks are all `$dff`.
      expect(boxes, hasLength(1));
      expect(boxes.single[2], '7');
      expect(svg, contains('>DFF ×7</text>'));
      // The four routed sinks' wires and the box's own wire, all dashed.
      expect(
        'stroke-dasharray="6.00 4.00"'.allMatches(svg).length,
        5,
      );
    });

    test(
      '--fanout-group module splits the hidden sinks by submodule',
      () async {
        if (!requireElkFfiLibrary()) return;
        final svg = await render(<String>[
          '--fanout-limit',
          '4',
          '--fanout-group',
          'module',
        ]);
        final counts = <int>[
          for (final m in box.allMatches(svg)) int.parse(m[2]!),
        ];
        expect(counts.length, greaterThan(1));
        expect(counts.fold<int>(0, (a, b) => a + b), 7);
      },
    );

    test('the default limit, 32, routes all 11; 0 leaves the net as it '
        'was', () async {
      if (!requireElkFfiLibrary()) return;
      for (final extra in <List<String>>[
        <String>[],
        <String>['--fanout-limit', '0'],
      ]) {
        final svg = await render(extra);
        expect(box.hasMatch(svg), isFalse, reason: '$extra');
        expect(svg, isNot(contains('stroke-dasharray')), reason: '$extra');
      }
    });
  });

  group('scopes', () {
    test('--scope draws that scope whole', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'inc.svg');
      final (code, out, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--scope',
        'top.u_inc',
        '--json',
      ]);
      expect(code, 0, reason: err);
      final groups = readGroups(File(svg).readAsStringSync());
      expect(groups.where((g) => g.kind == 'frame'), <SvgGroup>[
        (kind: 'frame', path: 'top.u_inc', driver: '', model: 'inc'),
      ]);
      expect(groups.where((g) => g.kind == 'cell').toSet(), <SvgGroup>{
        (
          kind: 'cell',
          path: r'top.u_inc.$add$inc.v:3$1',
          driver: '',
          model: r'$add',
        ),
      });
      // Two-bit ports: both bits of y come from the one adder pin.
      expect(groups.where((g) => g.kind == 'port').toSet(), <SvgGroup>{
        (
          kind: 'port',
          path: 'top.u_inc.a',
          driver: 'top.u_inc.a',
          model: 'inc',
        ),
        (
          kind: 'port',
          path: 'top.u_inc.y',
          driver: r'top.u_inc.$add$inc.v:3$1.Y',
          model: 'inc',
        ),
      });
      final frames =
          ((jsonDecode(out) as Map<String, Object?>)['body']!
                  as Map<String, Object?>)['frames']!
              as List<Object?>;
      expect(frames.single, containsPair('scope', 'top.u_inc'));
      expect(
        (frames.single! as Map<String, Object?>)['targets'],
        <Object?>[
          <String, Object?>{'kind': 'scope', 'name': 'top.u_inc'},
        ],
      );
    });

    test('a name below --scope is read from it', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'adder.svg');
      final (code, _, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--scope',
        'top.u_inc',
        '--instance',
        r'$add$inc.v:3$1',
      ]);
      expect(code, 0, reason: err);
      final groups = readGroups(File(svg).readAsStringSync());
      expect(
        groups.where((g) => g.kind == 'frame').map((g) => g.path),
        <String>['top.u_inc'],
      );
      expect(
        groups.where((g) => g.kind == 'cell').map((g) => g.path),
        <String>[r'top.u_inc.$add$inc.v:3$1'],
      );
    });

    test('targets in two scopes are two frames, in the order named', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'two.svg');
      final (code, out, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--cone',
        'top.y',
        '--depth',
        '1',
        '--instance',
        r'top.u_inc.$add$inc.v:3$1',
        '--json',
      ]);
      expect(code, 0, reason: err);
      final groups = readGroups(File(svg).readAsStringSync());
      expect(groups.where((g) => g.kind == 'frame').toList(), <SvgGroup>[
        (kind: 'frame', path: 'top', driver: '', model: 'top'),
        (kind: 'frame', path: 'top.u_inc', driver: '', model: 'inc'),
      ]);
      expect(
        groups.where((g) => g.kind == 'cell').map((g) => g.path).toSet(),
        <String>{'top.q_reg', r'top.u_inc.$add$inc.v:3$1'},
      );
      final frames =
          ((jsonDecode(out) as Map<String, Object?>)['body']!
                  as Map<String, Object?>)['frames']!
              as List<Object?>;
      expect(
        <Object?>[for (final f in frames) (f! as Map)['scope']],
        <Object?>['top', 'top.u_inc'],
      );
    });

    test('an unknown --scope is input_error scope.not_found', () async {
      final svg = p.join(dir.path, 'never.svg');
      final (code, out, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--scope',
        'top.nope',
        '--json',
      ]);
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['outcome'], 'input_error');
      expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.inputError));
      expect(codes(doc), <String>['scope.not_found']);
      final error =
          (doc['diagnostics']! as List<Object?>).single!
              as Map<String, Object?>;
      expect(error['message'], contains('top.nope'));
      expect(error['fix'], contains('netcrux info'));
      expect(File(svg).existsSync(), isFalse);
    });
  });

  group('--liberty', () {
    final cells = p.absolute('test', 'fixtures', 'liberty', 'cells.lib');
    final top = p.absolute('spec', 'fixtures', 'top.v');
    final inc = p.absolute('spec', 'fixtures', 'inc.v');

    /// A command line whose Yosys elaborates every design into counter.json
    /// and keeps, for each run, the text of the request's first source,
    /// read while the run is on (the stub file is gone afterwards).
    (NetCruxCli, _StubReadingElaborator) withYosys() {
      final yosys = _StubReadingElaborator(counter);
      return (
        NetCruxCli(
          telemetry: () => null,
          reader: NetDesignReader(elaborator: yosys),
        ),
        yosys,
      );
    }

    test('the design fingerprint covers the library', () async {
      // Stopped at an unknown target, after the design is read, so no layout
      // engine is needed. Fingerprints by hand (`shasum -a 256`): the lines
      // `739d…b957  counter.json`, `25f8…1acf  cells.lib` and `top=` give
      // 95fd3c3a…; without the library, the counter's 9c357bbc… as in
      // spec/mcp/goldens/connections/input_error.json.
      Future<String> fingerprint(List<String> extra) async {
        final (_, out, _) = await run(cli(), <String>[
          'render',
          counter,
          '--svg',
          p.join(dir.path, 'never.svg'),
          '--cone',
          'top.nope',
          ...extra,
          '--json',
        ]);
        final doc = jsonDecode(out) as Map<String, Object?>;
        expect(codes(doc), <String>['name.not_found']);
        final design = doc['design']! as Map<String, Object?>;
        final print = design['fingerprint']! as Map<String, Object?>;
        return print['value']! as String;
      }

      expect(
        await fingerprint(<String>['--liberty', cells]),
        '95fd3c3a25defd6510f7546553b504a72058e0d09182eb782fe9ffacef64f51a',
      );
      expect(
        await fingerprint(const <String>[]),
        '9c357bbc1db5232344afdd61faef3f8e7cfee25c52e928c468fa13931db0e388',
      );
    });

    test("sources reach Yosys after the library's black-box stubs", () async {
      final (cli, yosys) = withYosys();
      final (_, out, _) = await run(cli, <String>[
        'render',
        top,
        inc,
        '--liberty',
        cells,
        '--svg',
        p.join(dir.path, 'never.svg'),
        '--cone',
        'top.nope',
        '--json',
      ]);
      expect(codes(jsonDecode(out) as Map<String, Object?>), <String>[
        'name.not_found',
      ]);
      final request = yosys.requests.single;
      expect(
        request.sources.skip(1).map((s) => s.path).toList(),
        <String>[top, inc],
      );
      final stub = yosys.firstSourceText.single;
      // cells.lib defines INV (A to Y) and NAND2 (A, B to Y).
      expect(stub, contains('module INV'));
      expect(stub, contains('module NAND2'));
      // The stub file is removed once the design is read.
      expect(File(request.sources.first.path).existsSync(), isFalse);
    });

    test('without --liberty the sources alone reach Yosys', () async {
      final (cli, yosys) = withYosys();
      await run(cli, <String>[
        'render',
        top,
        inc,
        '--svg',
        p.join(dir.path, 'never.svg'),
        '--cone',
        'top.nope',
        '--json',
      ]);
      expect(
        yosys.requests.single.sources.map((s) => s.path).toList(),
        <String>[top, inc],
      );
    });

    for (final (what, write) in <(String, void Function(File))>[
      ('not Liberty', (f) => f.writeAsStringSync('library (x) { cell ( }\n')),
      ('missing', (_) {}),
    ]) {
      test('a library that is $what is input_error liberty.unreadable, and '
          'Yosys never runs', () async {
        final bad = File(p.join(dir.path, 'bad.lib'));
        write(bad);
        final (cli, yosys) = withYosys();
        final svg = p.join(dir.path, 'never.svg');
        final (code, out, _) = await run(cli, <String>[
          'render',
          top,
          inc,
          '--liberty',
          bad.path,
          '--svg',
          svg,
          '--json',
        ]);
        final doc = jsonDecode(out) as Map<String, Object?>;
        expect(doc['outcome'], 'input_error');
        expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.inputError));
        expect(codes(doc), <String>['liberty.unreadable']);
        final error =
            (doc['diagnostics']! as List<Object?>).single!
                as Map<String, Object?>;
        expect(error['message'], contains(bad.path));
        expect(yosys.requests, isEmpty);
        expect(File(svg).existsSync(), isFalse);
      });
    }
  });

  group('targets', () {
    Future<List<SvgGroup>> drawn(List<String> args) async {
      final svg = p.join(dir.path, 'part.svg');
      final (code, _, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        ...args,
      ]);
      expect(code, 0, reason: err);
      return readGroups(File(svg).readAsStringSync());
    }

    Set<String> paths(List<SvgGroup> groups, String kind) => <String>{
      for (final g in groups)
        if (g.kind == kind) g.path,
    };

    test('a cone of y one level in is q_reg and the port', () async {
      if (!requireElkFfiLibrary()) return;
      final groups = await drawn(<String>['--cone', 'top.y', '--depth', '1']);
      expect(paths(groups, 'cell'), <String>{'top.q_reg'});
      expect(paths(groups, 'port'), <String>{'top.y'});
    });

    test('a cone of a pin, read from just below the top', () async {
      if (!requireElkFfiLibrary()) return;
      final groups = await drawn(<String>[
        '--cone',
        'q_reg.D',
        '--depth',
        '1',
      ]);
      expect(paths(groups, 'cell'), <String>{'top.q_reg', 'top.u_inc'});
    });

    test('--direction picks the way a cone walks', () async {
      if (!requireElkFfiLibrary()) return;
      // u_inc's input `a` comes from the port `a`; its output feeds q_reg.
      final fanin = await drawn(<String>[
        '--cone',
        'top.u_inc',
        '--depth',
        '1',
      ]);
      expect(paths(fanin, 'cell'), <String>{'top.u_inc'});
      expect(paths(fanin, 'port'), <String>{'top.a'});
      final fanout = await drawn(<String>[
        '--cone',
        'top.u_inc',
        '--depth',
        '1',
        '--direction',
        'fanout',
      ]);
      expect(paths(fanout, 'cell'), <String>{'top.u_inc', 'top.q_reg'});
      expect(paths(fanout, 'port'), isEmpty);
      final both = await drawn(<String>[
        '--cone',
        'top.u_inc',
        '--depth',
        '1',
        '--direction',
        'both',
      ]);
      expect(paths(both, 'cell'), <String>{'top.u_inc', 'top.q_reg'});
      expect(paths(both, 'port'), <String>{'top.a'});
    });

    test('an instance is the cell and one step each way', () async {
      if (!requireElkFfiLibrary()) return;
      final groups = await drawn(<String>['--instance', 'top.u_inc']);
      expect(paths(groups, 'cell'), <String>{'top.u_inc', 'top.q_reg'});
      expect(paths(groups, 'port'), <String>{'top.a'});
    });

    test('a net is its driver and its loads', () async {
      if (!requireElkFfiLibrary()) return;
      final groups = await drawn(<String>['--net', 'top.n']);
      expect(paths(groups, 'cell'), <String>{'top.u_inc', 'top.q_reg'});
      expect(paths(groups, 'net'), contains('top.n'));
    });

    test('a title, a caption and a legend frame the drawing', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'framed.svg');
      final (code, _, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--cone',
        'top.y',
        '--title',
        'Counter <y>',
        '--caption',
        'one\ntwo',
        '--legend',
      ]);
      expect(code, 0);
      final text = File(svg).readAsStringSync();
      expect(text, contains('<text class="title"'));
      expect(text, contains('Counter &lt;y&gt;'));
      expect(text, contains('>one</text>'));
      expect(text, contains('>two</text>'));
      expect(text, contains('<g class="legend">'));
      expect(text, contains('cone of top.y, fan-in, 2 levels'));
      expect(readGroups(text).where((g) => g.kind == 'frame'), hasLength(1));
      // One cone is drawn plain, as the app draws one trace.
      expect(text, isNot(contains('class="traces"')));
      expect(text, isNot(contains('class="legend-trace"')));
    });

    // netcrux#107. The colours are the trace palette's first two on the dark
    // theme, Okabe and Ito's sky blue (86,180,233) and vermillion (213,94,0),
    // written out by hand.
    test('two cones in one scope are two traces, each in its colour, and the '
        'legend gives each line its swatch', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'two-cones.svg');
      final (code, _, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--cone',
        'top.y',
        '--cone',
        'top.u_inc',
        '--depth',
        '1',
        '--legend',
      ]);
      expect(code, 0, reason: err);
      final text = File(svg).readAsStringSync();
      expect(readGroups(text).where((g) => g.kind == 'frame'), hasLength(1));
      expect(text, contains('<g class="traces">'));
      expect(text, contains('class="trace"'));
      expect(text, contains('stroke="#56B4E9"'));
      expect(text, contains('stroke="#D55E00"'));
      expect(
        RegExp(
          '<line class="legend-trace"[^>]*stroke="#56B4E9"',
        ).hasMatch(text),
        isTrue,
      );
      expect(
        RegExp(
          '<line class="legend-trace"[^>]*stroke="#D55E00"',
        ).hasMatch(text),
        isTrue,
      );
    });

    test('two cones without a legend still carry both colours', () async {
      if (!requireElkFfiLibrary()) return;
      final svg = p.join(dir.path, 'two-cones-plain.svg');
      final (code, _, err) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--cone',
        'top.y',
        '--cone',
        'top.u_inc',
        '--depth',
        '1',
        '--theme',
        'light',
      ]);
      expect(code, 0, reason: err);
      final text = File(svg).readAsStringSync();
      // The light theme's first two: blue (0,114,178) and vermillion.
      expect(text, contains('stroke="#0072B2"'));
      expect(text, contains('stroke="#D55E00"'));
      expect(text, isNot(contains('class="legend-trace"')));
    });
  });

  group('the two doors', () {
    test('the tool answers what render --json writes', () async {
      if (!requireElkFfiLibrary()) return;
      final design = p.join(dir.path, 'counter.json');
      File(counter).copySync(design);
      final svg = p.join(dir.path, 'out', 'cone.svg');
      final text = await callText(cli(), dir.path, <String, Object?>{
        'design': <String>[design],
        'cone': <String>['top.y'],
        'svg': svg,
      });
      final fromTool = File(svg).readAsStringSync();
      final (code, out, _) = await run(cli(), <String>[
        'render',
        design,
        '--cone',
        'top.y',
        '--svg',
        svg,
        '--json',
      ]);
      expect(code, 0);
      expect(text, out);
      expect(File(svg).readAsStringSync(), fromTool);
    });

    test('a path outside the root is refused and nothing written', () async {
      final design = p.join(dir.path, 'counter.json');
      File(counter).copySync(design);
      final outside = Directory.systemTemp.createTempSync('netcrux_outside_');
      addTearDown(() => outside.deleteSync(recursive: true));
      final svg = p.join(outside.path, 'escape.svg');
      final doc =
          jsonDecode(
                await callText(cli(), dir.path, <String, Object?>{
                  'design': <String>[design],
                  'svg': svg,
                }),
              )
              as Map<String, Object?>;
      expect(doc['outcome'], 'usage_error');
      expect(File(svg).existsSync(), isFalse);
    });
  });

  // Overlay targets by hand from counter.json: `top.q_reg` is a drawn cell
  // of `top`, `top.n` the net `u_inc.y` drives; `top.nope` is not there.
  group('overlays', () {
    const overlayText = '''
{
  "version": 1,
  "source": "lint",
  "items": [
    {"kind": "cell", "path": "top.q_reg", "color": "#d62728",
     "severity": "error", "message": "latch inferred"},
    {"kind": "net", "path": "top.n", "color": "#00ff00", "width": 3},
    {"kind": "cell", "path": "top.nope", "color": "#000000"}
  ]
}
''';

    test(
      '--overlay draws the marks; a miss is a warning at its line',
      () async {
        if (!requireElkFfiLibrary()) return;
        final overlay = File(p.join(dir.path, 'lint.json'))
          ..writeAsStringSync(overlayText);
        final svg = p.join(dir.path, 'marked.svg');
        final (code, out, err) = await run(cli(), <String>[
          'render',
          counter,
          '--svg',
          svg,
          '--overlay',
          overlay.path,
          '--json',
        ]);
        expect(code, 0, reason: err);
        final doc = jsonDecode(out) as Map<String, Object?>;
        expect(doc['outcome'], 'completed');
        final warning =
            (doc['diagnostics']! as List<Object?>).single!
                as Map<String, Object?>;
        expect(warning['code'], 'overlay.unresolved');
        expect(warning['severity'], 'warning');
        expect(warning['message'], contains('the design has no cell top.nope'));
        // NetCrux diagnostics carry no location (the envelope's `location`
        // is null); the message names the line.
        expect(warning['message'], startsWith('overlay item 3 '));
        expect(warning['location'], isNull);
        final text = File(svg).readAsStringSync();
        expect(
          text,
          contains(
            '<g class="overlay-mark" data-kind="cell" data-path="top.q_reg" '
            'data-severity="error">',
          ),
        );
        expect(text, contains('stroke="#d62728"'));
        expect(
          text,
          contains(
            '<g class="overlay-mark" data-kind="net" data-path="top.n">',
          ),
        );
        expect(text, contains('stroke="#00ff00" stroke-width="3.00"'));
        final envelope =
            jsonDecode(
                  File(
                    p.join('spec', 'mcp', 'schemas', 'document.schema.json'),
                  ).readAsStringSync(),
                )
                as Map<String, Object?>;
        expect(jsonSchemaProblems(doc, envelope), isEmpty);
      },
    );

    test('a malformed overlay is input_error naming its line, the design '
        'never read', () async {
      final overlay = File(p.join(dir.path, 'bad.json'))
        ..writeAsStringSync(
          '{\n  "version": 1,\n  "items": [\n'
          '    {"kind": "cell", "path": "top.q_reg", "width": 99}\n  ]\n}',
        );
      final svg = p.join(dir.path, 'never.svg');
      final (code, out, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--overlay',
        overlay.path,
        '--json',
      ]);
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['outcome'], 'input_error');
      expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.inputError));
      expect(codes(doc), <String>['overlay.malformed']);
      final error =
          (doc['diagnostics']! as List<Object?>).single!
              as Map<String, Object?>;
      expect(error['message'], contains('line 4: "width" is 99'));
      expect(error['message'], contains(overlay.path));
      // Refused before the design was read: no fingerprint, no file.
      expect(doc['design'], isNull);
      expect(File(svg).existsSync(), isFalse);
    });

    test('a missing overlay is input_error', () async {
      final (_, out, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        p.join(dir.path, 'never.svg'),
        '--overlay',
        p.join(dir.path, 'none.json'),
        '--json',
      ]);
      expect(codes(jsonDecode(out) as Map<String, Object?>), <String>[
        'overlay.unreadable',
      ]);
    });

    test(
      'the tool with an overlay answers what render --json writes',
      () async {
        if (!requireElkFfiLibrary()) return;
        final design = p.join(dir.path, 'counter.json');
        File(counter).copySync(design);
        final overlay = File(p.join(dir.path, 'lint.json'))
          ..writeAsStringSync(overlayText);
        final svg = p.join(dir.path, 'out', 'marked.svg');
        final text = await callText(cli(), dir.path, <String, Object?>{
          'design': <String>[design],
          'svg': svg,
          'overlay': overlay.path,
        });
        final fromTool = File(svg).readAsStringSync();
        final (code, out, _) = await run(cli(), <String>[
          'render',
          design,
          '--svg',
          svg,
          '--overlay',
          overlay.path,
          '--json',
        ]);
        expect(code, 0);
        expect(text, out);
        expect(File(svg).readAsStringSync(), fromTool);
        expect(fromTool, contains('class="overlay"'));
      },
    );

    test('an overlay outside the root is refused, nothing written', () async {
      final design = p.join(dir.path, 'counter.json');
      File(counter).copySync(design);
      final outside = Directory.systemTemp.createTempSync('netcrux_outside_');
      addTearDown(() => outside.deleteSync(recursive: true));
      final overlay = File(p.join(outside.path, 'lint.json'))
        ..writeAsStringSync(overlayText);
      final svg = p.join(dir.path, 'never.svg');
      final doc =
          jsonDecode(
                await callText(cli(), dir.path, <String, Object?>{
                  'design': <String>[design],
                  'svg': svg,
                  'overlay': overlay.path,
                }),
              )
              as Map<String, Object?>;
      expect(doc['outcome'], 'usage_error');
      expect(File(svg).existsSync(), isFalse);
    });
  });

  group('refusals', () {
    for (final (flag, name) in <(String, String)>[
      ('--cone', 'top.nope'),
      ('--net', 'top.u_inc'),
      ('--instance', 'top.n'),
    ]) {
      test('$flag $name is input_error with a fix', () async {
        final svg = p.join(dir.path, 'never.svg');
        final (code, out, _) = await run(cli(), <String>[
          'render',
          counter,
          '--svg',
          svg,
          flag,
          name,
          '--json',
        ]);
        final doc = jsonDecode(out) as Map<String, Object?>;
        expect(doc['outcome'], 'input_error');
        expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.inputError));
        expect(codes(doc), <String>['name.not_found']);
        final error = (doc['diagnostics']! as List<Object?>).single!;
        expect((error as Map<String, Object?>)['fix'], contains('search'));
        expect(File(svg).existsSync(), isFalse);
      });
    }

    test('a missing layout library is engine_error naming the file', () async {
      final svg = p.join(dir.path, 'never.svg');
      final (code, out, _) = await run(
        cli(
          solver: () => NativeElkSolver.open(
            opener: (path) => throw ArgumentError('no such library: $path'),
          ),
        ),
        <String>['render', counter, '--svg', svg, '--json'],
      );
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['outcome'], 'engine_error');
      expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.engineError));
      expect(codes(doc), <String>['engine.missing']);
      final error =
          (doc['diagnostics']! as List<Object?>).single!
              as Map<String, Object?>;
      expect(error['message'], contains(elkFfiLibraryFileName()));
      expect(error['fix'], contains(elkFfiLibraryFileName()));
      expect(doc['body'], isNull);
      expect(File(svg).existsSync(), isFalse);
    });

    test('a net with nothing drawn is input_error render.not_drawn', () async {
      // `spare` connects to nothing, so no wire carries it.
      final svg = p.join(dir.path, 'never.svg');
      final (code, out, _) = await run(cli(), <String>[
        'render',
        counter,
        '--svg',
        svg,
        '--net',
        'top.spare',
        '--json',
      ]);
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['outcome'], 'input_error');
      expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.inputError));
      expect(codes(doc), <String>['render.not_drawn']);
      expect(File(svg).existsSync(), isFalse);
    });

    test(
      'an SVG that cannot be written is input_error render.unwritable',
      () async {
        if (!requireElkFfiLibrary()) return;
        // The SVG's directory would be a file.
        final blocker = File(p.join(dir.path, 'blocker'))
          ..writeAsStringSync('');
        final svg = p.join(blocker.path, 'out.svg');
        final (code, out, _) = await run(cli(), <String>[
          'render',
          counter,
          '--svg',
          svg,
          '--json',
        ]);
        final doc = jsonDecode(out) as Map<String, Object?>;
        expect(doc['outcome'], 'input_error');
        expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.inputError));
        expect(codes(doc), <String>['render.unwritable']);
        expect(doc['body'], isNull);
      },
    );

    test('a compiled binary whose bundle lacks the library is engine_error '
        'naming the path it expected, and loads nothing else', () async {
      // A `dart build cli` bundle with no lib/: the command line's own
      // resolution, with no stand-in opener. The working directory holds a
      // development build when tests run from the checkout; it must not be
      // opened in the bundle's place.
      final exe = File(p.join(dir.path, 'bundle', 'bin', 'netcrux'))
        ..createSync(recursive: true);
      final svg = p.join(dir.path, 'never.svg');
      final (code, out, _) = await run(
        cli(
          solver: () =>
              NativeElkSolver.open(commandLine: true, executable: exe.path),
        ),
        <String>['render', counter, '--svg', svg, '--json'],
      );
      final doc = jsonDecode(out) as Map<String, Object?>;
      expect(doc['outcome'], 'engine_error');
      expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.engineError));
      expect(codes(doc), <String>['engine.missing']);
      final error =
          (doc['diagnostics']! as List<Object?>).single!
              as Map<String, Object?>;
      expect(
        error['message'],
        contains(p.join(dir.path, 'bundle', 'lib', elkFfiLibraryFileName())),
      );
      expect(File(svg).existsSync(), isFalse);
    });

    for (final (args, says) in <(List<String>, String)>[
      (<String>['--png', 'x.png'], 'SVG only'),
      (<String>[], '--svg'),
      (<String>['--svg', 'x.pdf'], 'not a .svg file'),
      (<String>['--svg', 'x.svg', '--depth', '9'], 'from 1 to 8'),
      (<String>['--svg', 'x.svg', '--direction', 'up'], 'fanin, fanout'),
      (<String>['--svg', 'x.svg', '--theme', 'blue'], 'dark or light'),
      (<String>['--svg', 'x.svg', '--fanout-limit', '-1'], '0 or more'),
      (<String>['--svg', 'x.svg', '--fanout-limit', 'many'], '0 or more'),
      (
        <String>['--svg', 'x.svg', '--fanout-group', 'colour'],
        'cell-type, module or pin-role',
      ),
    ]) {
      test('${args.join(' ')} is usage_error', () async {
        final (code, out, _) = await run(cli(), <String>[
          'render',
          counter,
          ...args,
          '--json',
        ]);
        final doc = jsonDecode(out) as Map<String, Object?>;
        expect(doc['outcome'], 'usage_error');
        expect(code, McpExitCodes.suite.exitCodeFor(McpOutcome.usageError));
        final message =
            ((doc['diagnostics']! as List<Object?>).single!
                    as Map<String, Object?>)['message']!
                as String;
        expect(message, contains(says));
      });
    }
  });
}
