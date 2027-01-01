// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// `netcrux notes` and `netcrux add-note`, and the `notes` and `add_note`
// tools (netcrux#112): the same bytes through both doors, the one file the
// write touches, the notes folder held inside the root, a note whose element
// is gone listed rather than lost, and the documents kept to their schemas.
//
// Expected values come from `spec/fixtures/counter.json` read by hand: top
// has cells `u_inc` (type `inc`) and `q_reg` (`$dff`), the 2-bit nets `a`
// (bits 3, 4), `y` (5, 6) and `n` (7, 8), and the 1-bit `clk` (2) and
// `spare` (9); `n` is driven by `u_inc.y`.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crux_annotations/crux_annotations_core.dart';
import 'package:crux_mcp/crux_mcp.dart';
import 'package:crux_mcp/crux_mcp_testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_target.dart';
import 'package:netcrux/domain/models/structural_witness.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/headless/note_commands.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:path/path.dart' as p;

import 'support/fake_elaborator.dart';
import 'support/json_schema_check.dart';

/// 2026-12-29T21:00:00.000Z.
final DateTime _now = DateTime.utc(2026, 12, 29, 21);
const int _nowMillis = 1798578000000;

Map<String, Object?> _schema(String name) =>
    jsonDecode(File(p.join('spec', 'mcp', 'schemas', name)).readAsStringSync())
        as Map<String, Object?>;

NetCruxCli _cli() => NetCruxCli(
  commands: <NetCommand>[
    ...openCoreNetCommands(),
    ...openCoreNoteCommands(clock: () => _now),
  ],
  reader: NetDesignReader(elaborator: FakeElaborator.failing()),
  telemetry: () => null,
);

/// A root holding a copy of counter.json.
Directory _root() {
  final dir = Directory.systemTemp.createTempSync('netcrux_notes_cli_');
  File(
    p.join('spec', 'fixtures', 'counter.json'),
  ).copySync(p.join(dir.path, 'counter.json'));
  return dir;
}

Future<(String, int)> _command(List<String> argv) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await _cli().run(argv, out: out, err: err);
  return (out.toString(), code);
}

Future<(String, bool)> _tool(
  String root,
  String tool,
  Map<String, Object?> arguments,
) async {
  final line = await _cli()
      .server(root: root)
      .handleLine(
        jsonEncode(<String, Object?>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': <String, Object?>{'name': tool, 'arguments': arguments},
        }),
      );
  final result =
      (jsonDecode(line!) as Map<String, Object?>)['result']!
          as Map<String, Object?>;
  final text =
      ((result['content']! as List<Object?>).single!
              as Map<String, Object?>)['text']!
          as String;
  return (text, result['isError']! as bool);
}

Map<String, Object?> _doc(String text) =>
    jsonDecode(text) as Map<String, Object?>;

Map<String, Object?> _body(String text) =>
    _doc(text)['body']! as Map<String, Object?>;

List<Map<String, Object?>> _diagnostics(String text) =>
    (_doc(text)['diagnostics']! as List<Object?>).cast<Map<String, Object?>>();

void main() {
  late Directory root;
  late String counter;
  late String folder;

  setUp(() {
    root = _root();
    counter = p.join(root.path, 'counter.json');
    folder = p.join(root.path, 'counter.json.netcrux-notes');
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('add-note', () {
    test(
      'a note on a cell: the one file written, named in the document',
      () async {
        final (text, code) = await _command(<String>[
          'add-note',
          counter,
          '--target',
          'top.q_reg',
          '--text',
          'What is the reset value?',
          '--author',
          'agent',
          '--json',
        ]);
        expect(code, 0, reason: text);
        final body = _body(text);
        final written = p.join(folder, 'an-$_nowMillis-0.json');
        expect(body['folder'], folder);
        expect(body['written'], written);
        expect(body['reply'], isNull);
        expect(
          Directory(
            root.path,
          ).listSync(recursive: true).map((e) => e.path).toSet(),
          <String>{counter, folder, written},
          reason: 'nothing else is written',
        );
        final note = body['note']! as Map<String, Object?>;
        expect(note['target'], <String, Object?>{
          'kind': 'cell',
          'id': 'q_reg',
          'module': 'top',
          'bit': null,
        });
        expect(note['name'], 'top.q_reg');
        expect(note['status'], 'anchored');
        expect(note['author'], 'agent');
        expect(note['created'], '2026-12-29T21:00:00.000Z');
        expect(note['same_design'], isTrue);
        expect(
          jsonSchemaProblems(body, _schema('add_note.body.schema.json')),
          isEmpty,
        );
        // The file is the record format, with the cell's structure as witness.
        final saved = decodeReviewNote(File(written).readAsStringSync());
        expect(saved.targetKind, AnnotationTargetKind.cell);
        expect(saved.witness?.facts['type'], r'$dff');
        final design = _doc(text)['design']! as Map<String, Object?>;
        expect(
          saved.designFingerprint,
          (design['fingerprint']! as Map<String, Object?>)['value'],
        );
      },
    );

    test('a note on one bit of a bus: the edge of that bit', () async {
      final (text, code) = await _command(<String>[
        'add-note',
        counter,
        '--target',
        'top.y[1]',
        '--text',
        'MSB',
        '--json',
      ]);
      expect(code, 0, reason: text);
      final note = _body(text)['note']! as Map<String, Object?>;
      // y's bits are [5, 6]: bit index 1 is Yosys bit 6.
      expect(note['target'], <String, Object?>{
        'kind': 'net',
        'id': 'e_6_0',
        'module': 'top',
        'bit': 6,
      });
      expect(note['name'], 'top.y[1]');
      expect(note['author'], isNull, reason: 'unsigned, never the OS user');
    });

    test('a bus named whole is refused: a note is on one bit', () async {
      final (text, code) = await _command(<String>[
        'add-note',
        counter,
        '--target',
        'top.y',
        '--text',
        'Bus',
        '--json',
      ]);
      expect(code, 65);
      expect(_diagnostics(text).last['code'], 'net.bit');
      expect(Directory(folder).existsSync(), isFalse);
    });

    test('a target the design does not have', () async {
      final (text, code) = await _command(<String>[
        'add-note',
        counter,
        '--target',
        'top.u_nothere',
        '--text',
        'x',
        '--json',
      ]);
      expect(code, 65);
      expect(_diagnostics(text).last['code'], 'target.not_found');
      expect(Directory(folder).existsSync(), isFalse);
    });

    test('neither or both of --target and --reply-to, or no text', () async {
      for (final argv in <List<String>>[
        <String>['add-note', counter, '--text', 'x', '--json'],
        <String>[
          'add-note',
          counter,
          '--text',
          'x',
          '--target',
          'top.q_reg',
          '--reply-to',
          'an-1-0',
          '--json',
        ],
        <String>['add-note', counter, '--target', 'top.q_reg', '--json'],
        <String>[
          'add-note',
          counter,
          '--target',
          'top.q_reg',
          '--text',
          ' ',
          '--json',
        ],
      ]) {
        final (text, code) = await _command(argv);
        expect(code, 64, reason: argv.join(' '));
        expect(_doc(text)['outcome'], 'usage_error');
      }
      expect(Directory(folder).existsSync(), isFalse);
    });

    test('a reply rewrites only its note, appended to the thread', () async {
      await _command(<String>[
        'add-note',
        counter,
        '--target',
        'top.q_reg',
        '--text',
        'Q?',
        '--json',
      ]);
      final other = writeReviewNote(
        folder,
        const Annotation(
          id: 'an-1-0',
          targetKind: AnnotationTargetKind.cell,
          targetId: 'u_inc',
          moduleName: 'top',
          body: 'Other',
          createdAtMillis: 1,
          updatedAtMillis: 1,
        ),
      );
      final otherBytes = File(other).readAsStringSync();
      final (text, code) = await _command(<String>[
        'add-note',
        counter,
        '--reply-to',
        'an-$_nowMillis-0',
        '--text',
        'Zero.',
        '--author',
        'Ada',
        '--json',
      ]);
      expect(code, 0, reason: text);
      final body = _body(text);
      expect(body['reply'], 0);
      final note = body['note']! as Map<String, Object?>;
      expect(note['replies'], <Object?>[
        <String, Object?>{
          'author': 'Ada',
          'time': '2026-12-29T21:00:00.000Z',
          'text': 'Zero.',
        },
      ]);
      expect(File(other).readAsStringSync(), otherBytes);
    });

    test('a reply to a note whose file has conflict markers is refused, and '
        'the file is left as it is', () async {
      Directory(folder).createSync();
      final file = File(p.join(folder, 'an-1-0.json'))
        ..writeAsStringSync('{\n<<<<<<< HEAD\n=======\n>>>>>>> b\n}\n');
      final (text, code) = await _command(<String>[
        'add-note',
        counter,
        '--reply-to',
        'an-1-0',
        '--text',
        'x',
        '--json',
      ]);
      expect(code, 65);
      final error = _diagnostics(text).last;
      expect(error['code'], 'note.unreadable');
      expect(error['message'], contains('${file.path}:2:'));
      expect(
        file.readAsStringSync(),
        '{\n<<<<<<< HEAD\n=======\n>>>>>>> b\n}\n',
      );
    });

    test('a reply to a note that does not exist', () async {
      final (text, code) = await _command(<String>[
        'add-note',
        counter,
        '--reply-to',
        'an-1-0',
        '--text',
        'x',
        '--json',
      ]);
      expect(code, 65);
      expect(_diagnostics(text).last['code'], 'note.not_found');
    });
  });

  group('notes', () {
    test('a design without a folder has no notes, and says so', () async {
      final (text, code) = await _command(<String>['notes', counter, '--json']);
      expect(code, 0);
      final body = _body(text);
      expect(body['exists'], isFalse);
      expect(body['notes'], isEmpty);
      expect(
        Directory(folder).existsSync(),
        isFalse,
        reason: 'notes writes nothing',
      );
      expect(
        jsonSchemaProblems(body, _schema('notes.body.schema.json')),
        isEmpty,
      );
    });

    test('a note whose element is gone is listed as missing, never dropped; '
        'a changed element as drifted', () async {
      writeReviewNote(
        folder,
        const Annotation(
          id: 'an-1-0',
          targetKind: AnnotationTargetKind.cell,
          targetId: 'u_removed',
          moduleName: 'top',
          body: 'Gone',
          createdAtMillis: 1,
          updatedAtMillis: 1,
        ),
      );
      writeReviewNote(
        folder,
        Annotation(
          id: 'an-2-0',
          targetKind: AnnotationTargetKind.cell,
          targetId: 'q_reg',
          moduleName: 'top',
          body: 'Was a latch',
          createdAtMillis: 2,
          updatedAtMillis: 2,
          witness: StructuralWitness(const <String, String>{
            'type': r'$dlatch',
          }),
          threadResolved: true,
        ),
      );
      final (text, code) = await _command(<String>['notes', counter, '--json']);
      expect(code, 0, reason: text);
      final body = _body(text);
      final notes = (body['notes']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(notes.map((n) => n['status']), <String>['missing', 'drifted']);
      expect(notes.first['name'], isNull);
      expect(notes.first['location'], isNull);
      expect(body['total'], 2);
      expect(body['open'], 1);
      expect(
        jsonSchemaProblems(body, _schema('notes.body.schema.json')),
        isEmpty,
      );

      final (openText, _) = await _command(<String>[
        'notes',
        counter,
        '--open',
        '--json',
      ]);
      expect(
        (_body(openText)['notes']! as List<Object?>).map(
          (n) => (n! as Map<String, Object?>)['id'],
        ),
        <String>['an-1-0'],
      );
    });

    test(
      'an unreadable file is a warning naming its line; the rest list',
      () async {
        writeReviewNote(
          folder,
          const Annotation(
            id: 'an-1-0',
            targetKind: AnnotationTargetKind.cell,
            targetId: 'q_reg',
            moduleName: 'top',
            body: 'Fine',
            createdAtMillis: 1,
            updatedAtMillis: 1,
          ),
        );
        final bad = File(p.join(folder, 'an-2-0.json'))
          ..writeAsStringSync('{\n=======\n}\n');
        final (text, code) = await _command(<String>[
          'notes',
          counter,
          '--json',
        ]);
        expect(code, 0);
        expect(_doc(text)['outcome'], 'completed');
        final warning = _diagnostics(text).singleWhere(
          (d) => d['code'] == 'notes.unreadable',
        );
        expect(warning['severity'], 'warning');
        expect(warning['message'], startsWith('${bad.path}:2: '));
        expect(_body(text)['notes']! as List<Object?>, hasLength(1));
      },
    );
  });

  group('the tool and the command line write the same bytes', () {
    test('add_note, then notes', () async {
      final other = _root();
      addTearDown(() => other.deleteSync(recursive: true));
      final (toolText, isError) = await _tool(
        root.path,
        'add_note',
        <String, Object?>{
          'design': <String>['counter.json'],
          'target': 'top.u_inc',
          'text': 'Check the increment width.',
          'author': 'agent',
          'title': 'Width',
        },
      );
      expect(isError, isFalse, reason: toolText);
      // The same write through the command line, into a second copy: the
      // two answers differ only in where the copy is.
      final (cliText, code) = await _command(<String>[
        'add-note',
        p.join(other.path, 'counter.json'),
        '--target',
        'top.u_inc',
        '--text',
        'Check the increment width.',
        '--author',
        'agent',
        '--title',
        'Width',
        '--json',
      ]);
      expect(code, 0, reason: cliText);
      String normal(String text, String at) => text
          .replaceAll(at, '<root>')
          .replaceAll(Uri.encodeComponent(at), '<root>');
      expect(normal(toolText, root.path), normal(cliText, other.path));
      expect(
        File(p.join(folder, 'an-$_nowMillis-0.json')).readAsStringSync(),
        File(
          p.join(
            other.path,
            'counter.json.netcrux-notes',
            'an-$_nowMillis-0.json',
          ),
        ).readAsStringSync(),
        reason: 'the same record bytes',
      );
      // Reading back, through each door, in one root: byte for byte.
      for (final arguments in <Map<String, Object?>>[
        <String, Object?>{
          'design': <String>['counter.json'],
        },
        <String, Object?>{
          'design': <String>['counter.json'],
          'open': true,
          'top': 'top',
        },
      ]) {
        final (toolList, _) = await _tool(root.path, 'notes', arguments);
        final (cliList, _) = await _command(<String>[
          'notes',
          counter,
          if (arguments['open'] == true) '--open',
          if (arguments['top'] != null) ...<String>['--top', 'top'],
          '--json',
        ]);
        expect(toolList, cliList);
      }
    });
  });

  group('a design of Liberty libraries only: refused with a document, as '
      'every command refuses it', () {
    // Two `.lib` files and nothing else name no notes folder
    // (reviewNotesAnchorForArguments gives null). The design open refuses
    // them with `design.liberty_unsupported` and exit 65, as `info` does.
    late String a;
    late String b;

    setUp(() {
      a = p.join(root.path, 'a.lib');
      b = p.join(root.path, 'b.lib');
      File(a).writeAsStringSync('library (a) { }\n');
      File(b).writeAsStringSync('library (b) { }\n');
    });

    void expectLibertyRefusal(String text, {String? reason}) {
      expect(_doc(text)['outcome'], 'input_error', reason: reason);
      expect(
        _diagnostics(text).map((d) => d['code']),
        contains('design.liberty_unsupported'),
        reason: reason,
      );
    }

    test('on the command line: the input_error document and exit 65', () async {
      for (final argv in <List<String>>[
        <String>['notes', a, b, '--json'],
        <String>[
          'add-note',
          a,
          b,
          '--target',
          'x',
          '--text',
          'y',
          '--json',
        ],
      ]) {
        final (text, code) = await _command(argv);
        expect(code, 65, reason: argv.join(' '));
        expectLibertyRefusal(text, reason: argv.join(' '));
      }
      expect(
        Directory(root.path).listSync().map((e) => p.basename(e.path)).toSet(),
        <String>{'counter.json', 'a.lib', 'b.lib'},
        reason: 'nothing written',
      );
    });

    test('over MCP: a tool result carrying the same document, never a '
        'JSON-RPC error', () async {
      for (final (tool, arguments) in <(String, Map<String, Object?>)>[
        (
          'notes',
          <String, Object?>{
            'design': <String>['a.lib', 'b.lib'],
          },
        ),
        (
          'add_note',
          <String, Object?>{
            'design': <String>['a.lib', 'b.lib'],
            'target': 'x',
            'text': 'y',
          },
        ),
      ]) {
        final line = await _cli()
            .server(root: root.path)
            .handleLine(
              jsonEncode(<String, Object?>{
                'jsonrpc': '2.0',
                'id': 1,
                'method': 'tools/call',
                'params': <String, Object?>{
                  'name': tool,
                  'arguments': arguments,
                },
              }),
            );
        final response = jsonDecode(line!) as Map<String, Object?>;
        expect(response['error'], isNull, reason: '$tool: $line');
        final (text, isError) = await _tool(root.path, tool, arguments);
        expect(isError, isTrue, reason: tool);
        expectLibertyRefusal(text, reason: tool);
      }
    });
  });

  group('confinement (rule 7): refused, nothing read, nothing written', () {
    test('a notes folder that is a link out of the root', () async {
      final outside = Directory.systemTemp.createTempSync('netcrux_notes_out_');
      addTearDown(() => outside.deleteSync(recursive: true));
      Link(folder).createSync(outside.path);
      for (final (tool, arguments) in <(String, Map<String, Object?>)>[
        (
          'notes',
          <String, Object?>{
            'design': <String>['counter.json'],
          },
        ),
        (
          'add_note',
          <String, Object?>{
            'design': <String>['counter.json'],
            'target': 'top.q_reg',
            'text': 'x',
          },
        ),
      ]) {
        final (text, isError) = await _tool(root.path, tool, arguments);
        expect(isError, isTrue, reason: tool);
        expect(_doc(text)['outcome'], 'usage_error', reason: tool);
        expect(
          _diagnostics(text).single['message'],
          contains('outside the root'),
        );
      }
      expect(outside.listSync(), isEmpty);
    });

    test('a link planted in the notes folder at the temporary name: '
        'notes.write_failed, nothing written out of the root', () async {
      final outside = Directory.systemTemp.createTempSync('netcrux_notes_out_');
      addTearDown(() => outside.deleteSync(recursive: true));
      final aim = p.join(outside.path, 'planted.json');
      Directory(folder).createSync();
      final planted = p.join(folder, '.an-$_nowMillis-0.json.$pid.fixed.tmp');
      Link(planted).createSync(aim);
      final cli = NetCruxCli(
        commands: <NetCommand>[
          ...openCoreNetCommands(),
          ...openCoreNoteCommands(clock: () => _now, tempSuffix: () => 'fixed'),
        ],
        reader: NetDesignReader(elaborator: FakeElaborator.failing()),
        telemetry: () => null,
      );
      final line = await cli
          .server(root: root.path)
          .handleLine(
            jsonEncode(<String, Object?>{
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'tools/call',
              'params': <String, Object?>{
                'name': 'add_note',
                'arguments': <String, Object?>{
                  'design': <String>['counter.json'],
                  'target': 'top.q_reg',
                  'text': 'x',
                },
              },
            }),
          );
      final result =
          (jsonDecode(line!) as Map<String, Object?>)['result']!
              as Map<String, Object?>;
      final text =
          ((result['content']! as List<Object?>).single!
                  as Map<String, Object?>)['text']!
              as String;
      expect(result['isError'], isTrue, reason: text);
      expect(_doc(text)['outcome'], 'input_error');
      expect(_diagnostics(text).last['code'], 'notes.write_failed');
      expect(File(aim).existsSync(), isFalse, reason: 'nothing outside');
      expect(outside.listSync(), isEmpty);
      expect(Link(planted).existsSync(), isTrue, reason: 'left alone');
      expect(
        Directory(folder).listSync().map((e) => e.path).toSet(),
        <String>{planted},
        reason: 'no note and no temporary file written',
      );
    });

    test('a design outside the root', () async {
      final outside = _root();
      addTearDown(() => outside.deleteSync(recursive: true));
      final (text, isError) = await _tool(
        root.path,
        'add_note',
        <String, Object?>{
          'design': <String>[p.join(outside.path, 'counter.json')],
          'target': 'top.q_reg',
          'text': 'x',
        },
      );
      expect(isError, isTrue);
      expect(_doc(text)['outcome'], 'usage_error');
      expect(
        Directory(
          p.join(outside.path, 'counter.json.netcrux-notes'),
        ).existsSync(),
        isFalse,
      );
    });

    test('over MCP a text that starts with - is accepted, as on the command '
        'line, and writes the same bytes', () async {
      final other = _root();
      addTearDown(() => other.deleteSync(recursive: true));
      const body = '- check the reset';
      final (toolText, isError) = await _tool(
        root.path,
        'add_note',
        <String, Object?>{
          'design': <String>['counter.json'],
          'target': 'top.q_reg',
          'text': body,
        },
      );
      expect(isError, isFalse, reason: toolText);
      final (cliText, code) = await _command(<String>[
        'add-note',
        p.join(other.path, 'counter.json'),
        '--target',
        'top.q_reg',
        '--text',
        body,
        '--json',
      ]);
      expect(code, 0, reason: cliText);
      String normal(String text, String at) => text
          .replaceAll(at, '<root>')
          .replaceAll(Uri.encodeComponent(at), '<root>');
      expect(normal(toolText, root.path), normal(cliText, other.path));
      expect(
        File(p.join(folder, 'an-$_nowMillis-0.json')).readAsStringSync(),
        File(
          p.join(
            other.path,
            'counter.json.netcrux-notes',
            'an-$_nowMillis-0.json',
          ),
        ).readAsStringSync(),
      );
    });

    test('over MCP an empty text is refused', () async {
      final (text, isError) = await _tool(
        root.path,
        'add_note',
        <String, Object?>{
          'design': <String>['counter.json'],
          'target': 'top.q_reg',
          'text': '',
        },
      );
      expect(isError, isTrue);
      expect(_doc(text)['outcome'], 'usage_error');
      expect(Directory(folder).existsSync(), isFalse);
    });
  });

  group('definitions', () {
    test('measured, and inside the budget with the open-core tools', () {
      final server = _cli().server(root: root.path);
      expectDefinitionBudget(
        server,
        perServer: kNetCruxMcpServerDefinitionCeiling,
      );
      final sizes = <String, int>{
        for (final t in server.tools) t.name: t.definitionLength,
      };
      // Measured (the design's contract addendum records them).
      expect(sizes['notes'], 481);
      expect(sizes['add_note'], 711);
      // info 421, search 635, connections 568, render 430 (419 and #105's
      // `overlay`, 11 net of the shorter description), the instructions 581.
      expect(mcpServerDefinitionLength(server), 3827);
      expect(
        mcpServerDefinitionLength(server),
        lessThanOrEqualTo(kNetCruxMcpServerDefinitionCeiling),
      );
    });

    test(
      'the writing tool says in its name and description what it writes',
      () {
        final tool = _cli().commands.whereType<AddNoteCommand>().single.tool;
        expect(tool.name, 'add_note');
        expect(
          tool.description,
          contains("Writes only the design's notes folder"),
        );
      },
    );
  });

  group('mutation proof (rule 8): the status words', () {
    // The oracle: the words of the design (notes.body.schema.json), derived
    // by hand from the suite's status table.
    bool agrees(String Function(CruxAnnotationStatus) words) =>
        words(CruxAnnotationStatus.resolved) == 'anchored' &&
        words(CruxAnnotationStatus.drifted) == 'drifted' &&
        words(CruxAnnotationStatus.unresolved) == 'missing' &&
        words(CruxAnnotationStatus.unanchoredToRow) == 'scope';

    test('the real mapping keeps the oracle', () {
      expect(agrees(reviewNoteStatusWord), isTrue);
    });

    test('a mapping that calls a gone element anchored fails it', () {
      String mutant(CruxAnnotationStatus s) =>
          s == CruxAnnotationStatus.unresolved
          ? 'anchored'
          : reviewNoteStatusWord(s);
      expect(agrees(mutant), isFalse);
    });

    test('a mapping that never reports drift fails it', () {
      String mutant(CruxAnnotationStatus s) => s == CruxAnnotationStatus.drifted
          ? 'anchored'
          : reviewNoteStatusWord(s);
      expect(agrees(mutant), isFalse);
    });
  });
}
