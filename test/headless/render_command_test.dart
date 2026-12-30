// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// `netcrux render`: the two doors give one document, the SVG reads back by
// its data-* attributes, a cone or an instance draws the part the app's cone
// view draws, and each refusal (an unknown target, a path outside the root,
// a missing layout library, a PNG) is said in the document.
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
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/headless/render_command.dart';
import 'package:netcrux/services/layout/elk_ffi_library_io.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:path/path.dart' as p;

import '../helpers/elk_ffi_library_gate.dart';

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
    });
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

    for (final (args, says) in <(List<String>, String)>[
      (<String>['--png', 'x.png'], 'SVG only'),
      (<String>[], '--svg'),
      (<String>['--svg', 'x.pdf'], 'not a .svg file'),
      (<String>['--svg', 'x.svg', '--depth', '9'], 'from 1 to 8'),
      (<String>['--svg', 'x.svg', '--direction', 'up'], 'fanin, fanout'),
      (<String>['--svg', 'x.svg', '--theme', 'blue'], 'dark or light'),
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
