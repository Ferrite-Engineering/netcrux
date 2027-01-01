// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// What the `design` arguments name and how a design is read: the kinds of
// file, the request Yosys gets, the top module, the fingerprint, and the two
// designs a server holds.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crux_mcp/crux_mcp.dart';
import 'package:crux_yosys/crux_yosys.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/services/links/netcrux_link.dart';
import 'package:netcrux/services/links/netcrux_link_placement.dart';
import 'package:path/path.dart' as p;

import '../helpers/delete_temp_dir.dart';
import 'support/fake_elaborator.dart';

void main() {
  final fixtures = p.absolute('spec', 'fixtures');
  final netlist = p.join(fixtures, 'counter.json');
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('netcrux_design_'));
  tearDown(() => deleteTempDir(dir));

  String write(String name, String text) {
    final file = File(p.join(dir.path, name))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    return file.path;
  }

  Future<Map<String, Object?>> doc(
    List<String> argv, {
    FakeElaborator? yosys,
  }) async {
    final out = StringBuffer();
    await NetCruxCli(
      reader: NetDesignReader(elaborator: yosys ?? FakeElaborator.failing()),
      telemetry: () => null,
    ).run(<String>[...argv, '--json'], out: out, err: StringBuffer());
    return jsonDecode(out.toString()) as Map<String, Object?>;
  }

  List<String> codes(Map<String, Object?> d) => <String>[
    for (final x in d['diagnostics']! as List<Object?>)
      (x! as Map<String, Object?>)['code']! as String,
  ];

  group('what a design argument is', () {
    test('by its name', () {
      expect(netDesignFileKind('/a/n.JSON'), NetDesignFileKind.netlist);
      expect(
        netDesignFileKind('/a/d.crux-project'),
        NetDesignFileKind.manifest,
      );
      expect(netDesignFileKind('/a/.crux-project'), NetDesignFileKind.manifest);
      expect(netDesignFileKind('/a/files.f'), NetDesignFileKind.filelist);
      expect(netDesignFileKind('/a/cells.lib'), NetDesignFileKind.liberty);
      expect(
        netDesignFileKind('/a/p.netcrux-project'),
        NetDesignFileKind.netcruxFile,
      );
      expect(netDesignFileKind('/a/s.netcrux'), NetDesignFileKind.netcruxFile);
      expect(netDesignFileKind('/a/top.sv'), NetDesignFileKind.source);
      expect(netDesignFileKind('/a/top.vhd'), NetDesignFileKind.source);
    });

    test('a netlist or a manifest is the whole design', () async {
      final d = await doc(<String>['info', netlist, p.join(fixtures, 'top.v')]);
      expect(d['outcome'], 'usage_error');
      expect(codes(d), <String>['design.mixed']);
    });

    test('a cell library is refused, from a filelist too', () async {
      final lib = write('cells.lib', 'library (x) {}\n');
      final d = await doc(<String>['info', p.join(fixtures, 'top.v'), lib]);
      expect(codes(d), <String>['design.liberty_unsupported']);
      final f = write('d.f', '${p.join(fixtures, 'top.v')}\ncells.lib\n');
      write('cells.lib', 'library (x) {}\n');
      expect(codes(await doc(<String>['info', f])), <String>[
        'design.liberty_unsupported',
      ]);
    });
  });

  group("the engine's path in the document", () {
    // Contracts section 2.3: `path` is the absolute path of the executable
    // that ran, or null when the product did not resolve one. A probe that
    // finds Yosys on PATH reports the bare name, which is not a path.
    Future<Object?> enginePath(String executablePath) async {
      // A source, so that Yosys is the engine that runs.
      final d = await doc(
        <String>['info', p.join(fixtures, 'top.v'), '--top', 'top'],
        yosys: FakeElaborator.writing(netlist, executablePath: executablePath),
      );
      expect(d['outcome'], 'completed');
      final engine =
          (d['engines']! as List<Object?>).single! as Map<String, Object?>;
      expect(engine['name'], 'yosys');
      return engine['path'];
    }

    test('a bare command name found on PATH is null', () async {
      expect(await enginePath('yosys'), isNull);
    });

    test('a path with a directory is written as the probe gave it', () async {
      expect(
        await enginePath('/opt/oss-cad-suite/bin/yosys'),
        '/opt/oss-cad-suite/bin/yosys',
      );
      expect(await enginePath(r'C:\tools\yosys.exe'), r'C:\tools\yosys.exe');
    });

    test('engineDocumentPath: null stays null, a bare name is null', () {
      expect(engineDocumentPath(null), isNull);
      expect(engineDocumentPath('yosys'), isNull);
      expect(engineDocumentPath('yosys.exe'), isNull);
      expect(engineDocumentPath('./yosys'), './yosys');
    });
  });

  group('the request Yosys gets', () {
    test("a filelist's sources, defines and include directories, in "
        'order', () async {
      final f = write(
        'd.f',
        '+define+WIDTH=4 +define+FAST\n+incdir+inc\n'
            '${p.join(fixtures, 'top.v')}\n${p.join(fixtures, 'inc.v')}\n',
      );
      final yosys = FakeElaborator.writing(netlist);
      final d = await doc(<String>['info', f, '--top', 'top'], yosys: yosys);
      expect(d['outcome'], 'completed');
      final request = yosys.requests.single;
      expect(request.sourcePaths, <String>[
        p.join(fixtures, 'top.v'),
        p.join(fixtures, 'inc.v'),
      ]);
      expect(request.defines, <String>['WIDTH=4', 'FAST']);
      expect(request.includePaths, <String>[p.join(dir.path, 'inc')]);
      expect(request.topModule, 'top');
      // The fingerprint covers the defines, sorted by name.
      final text = StringBuffer();
      for (final s in <String>['top.v', 'inc.v']) {
        text.write(
          '${sha256.convert(File(p.join(fixtures, s)).readAsBytesSync())}'
          '  $s\n',
        );
      }
      text.write('top=top\ndefine FAST=\ndefine WIDTH=4\n');
      expect(
        ((d['design']! as Map<String, Object?>)['fingerprint']!
            as Map<String, Object?>)['value'],
        sha256.convert(utf8.encode(text.toString())).toString(),
      );
    });

    test("a manifest's sources and its declared top; its locations carry "
        'no link', () async {
      final m = write(
        'd.crux-project',
        'version: 1\ndesign:\n  top: top\n  sources:\n'
            '    - ${p.join(fixtures, 'top.v')}\n'
            '    - ${p.join(fixtures, 'inc.v')}\n',
      );
      final yosys = FakeElaborator.writing(netlist);
      final d = await doc(<String>['search', m, 'u_inc'], yosys: yosys);
      expect(yosys.requests.single.topModule, 'top');
      final hit =
          ((d['body']! as Map<String, Object?>)['hits']! as List<Object?>)
                  .first!
              as Map<String, Object?>;
      final location = hit['location']! as Map<String, Object?>;
      expect(location['file'], m);
      expect(location['link'], isNull);
    });

    // netcrux#110: as the app does, a design the built-in reader stops at in
    // its own sources is read again with yosys-slang, recognised construct
    // or not (here an assignment pattern, OpenTitan's prim_alert_pkg.sv).
    for (final hasSlang in <bool>[true, false]) {
      test('a built-in reader stop is read again with yosys-slang only when '
          'Yosys has it (${hasSlang ? 'has' : 'lacks'} it)', () async {
        final source = write(
          'top.sv',
          File(p.join(fixtures, 'top.v')).readAsStringSync(),
        );
        final yosys = FakeElaborator(
          YosysRunFailure(
            exitCode: 1,
            stdout: '',
            stderr: "$source:19: ERROR: syntax error, unexpected ':'\n",
            kind: YosysFailureKind.nonZeroExit,
          ),
          slangResult: hasSlang
              ? YosysRunSuccess(
                  rawJson: File(netlist).readAsStringSync(),
                  stdout: '',
                  stderr: '',
                )
              : null,
        );
        final d = await doc(<String>['info', source], yosys: yosys);
        expect(
          yosys.requests.map((r) => r.frontend),
          hasSlang
              ? <YosysFrontend>[YosysFrontend.verilog, YosysFrontend.slang]
              : <YosysFrontend>[YosysFrontend.verilog],
        );
        expect(d['outcome'] == 'completed', hasSlang);
      });
    }

    test('a single source is cited, and linked', () async {
      final source = write(
        'top.v',
        File(p.join(fixtures, 'top.v')).readAsStringSync(),
      );
      final d = await doc(<String>[
        'connections',
        source,
        'top.u_inc',
      ], yosys: FakeElaborator.writing(netlist));
      final location =
          (d['body']! as Map<String, Object?>)['location']!
              as Map<String, Object?>;
      expect(location['file'], source);
      expect(
        location['link'],
        netCruxLink(source, kind: McpElementKind.cell, name: 'top.u_inc'),
      );
    });

    test("a single source's search hits carry links the app opens: each "
        'parses, names the source and the element, and is placed', () async {
      final source = write(
        'top.v',
        File(p.join(fixtures, 'top.v')).readAsStringSync(),
      );
      final yosys = FakeElaborator.writing(netlist);
      final d = await doc(<String>['search', source, 'a'], yosys: yosys);
      final model = (await NetDesignReader(
        elaborator: yosys,
      ).read(await resolveNetDesign(<String>[source]))).$1!.model;
      final hits =
          (d['body']! as Map<String, Object?>)['hits']! as List<Object?>;
      var linked = 0;
      for (final h in hits.cast<Map<String, Object?>>()) {
        final location = h['location']! as Map<String, Object?>;
        final link = location['link'] as String?;
        if (link == null) continue;
        linked++;
        final read = (parseNetCruxLink(link) as NetCruxLinkParsed).link;
        expect(read.file, source);
        expect(location['file'], source);
        expect(read.name, h['path']);
        expect(
          findNetCruxLinkElement(model, read.kind!, read.name!),
          isNotNull,
          reason: link,
        );
      }
      // top.a, top.u_inc.$add..., top.u_inc.a and the two ports; top.spare
      // drives nothing the schematic draws.
      expect(linked, 5);
    });

    test('two sources carry no link, since one file alone does not '
        'elaborate, and each location names the file declaring its '
        'element, not the first one given', () async {
      // `top.u_inc` is declared in top.v (its `src`, `top.v:8.7-8.38`), the
      // second file given; `top.u_inc.y` in inc.v (`inc.v:1.45-1.46`).
      final d = await doc(<String>[
        'connections',
        p.join(fixtures, 'inc.v'),
        p.join(fixtures, 'top.v'),
        'top.u_inc',
      ], yosys: FakeElaborator.writing(netlist));
      expect(d['outcome'], 'completed');
      final location =
          (d['body']! as Map<String, Object?>)['location']!
              as Map<String, Object?>;
      expect(location['file'], p.join(fixtures, 'top.v'));
      expect(location['link'], isNull);
      final y = await doc(<String>[
        'connections',
        p.join(fixtures, 'top.v'),
        p.join(fixtures, 'inc.v'),
        'top.u_inc.y',
      ], yosys: FakeElaborator.writing(netlist));
      final body = y['body']! as Map<String, Object?>;
      expect(body['path'], 'top.u_inc.y');
      expect(
        (body['location']! as Map<String, Object?>)['file'],
        p.join(fixtures, 'inc.v'),
      );
    });

    test('a location names the declaring file by its path, by the trailing '
        'segments of a relative `src` when one design file ends with them, '
        'or an absolute header; else the first file', () async {
      final a = write(p.join('a', 'top.v'), 'module top; endmodule\n');
      final b = write(p.join('b', 'top.v'), 'module top; endmodule\n');
      final inc = write(p.join('a', 'inc.v'), 'module inc; endmodule\n');
      final input = await resolveNetDesign(<String>[a, inc]);
      expect(input.citation, a);
      expect(input.citesDeclaringFile, isTrue);
      expect(input.declaringFile(inc), inc);
      expect(input.declaringFile('inc.v'), inc);
      expect(input.declaringFile(p.join('a', 'inc.v')), inc);
      expect(input.declaringFile(p.join('b', 'inc.v')), isNull);
      expect(input.declaringFile(p.join('..', 'inc.v')), isNull);
      final header = p.join(dir.path, 'defs.vh');
      expect(input.declaringFile(header), header);
      expect(input.declaringFile('defs.vh'), isNull);
      // Two design files end with `top.v`: neither is chosen.
      final both = await resolveNetDesign(<String>[a, b]);
      expect(both.declaringFile('top.v'), isNull);
      expect(both.declaringFile(b), b);
      // A filelist or a netlist is cited by that file.
      final f = write('d.f', '$a\n$inc\n');
      expect((await resolveNetDesign(<String>[f])).citesDeclaringFile, isFalse);
      expect(
        (await resolveNetDesign(<String>[netlist])).citesDeclaringFile,
        isFalse,
      );
    });
  });

  group('a top given with one source file', () {
    // A link names no top: the app elaborates the one file it opens with no
    // top, as Yosys's `hierarchy -auto-top` picks it. So a link is kept only
    // where that elaboration has the top the answer was read at.
    //
    // `pair.v` is top.v and inc.v in one file. With no top, Yosys picks
    // `top`, the module nothing instantiates (counter.json, which marks
    // `top`); at `--top inc` it keeps `inc` alone and marks it.
    String incAlone() {
      final json =
          jsonDecode(File(netlist).readAsStringSync()) as Map<String, Object?>;
      final inc =
          (json['modules']! as Map<String, Object?>)['inc']!
              as Map<String, Object?>;
      return jsonEncode(<String, Object?>{
        'modules': <String, Object?>{
          'inc': <String, Object?>{
            ...inc,
            'attributes': <String, Object?>{
              ...inc['attributes']! as Map<String, Object?>,
              'top': '00000000000000000000000000000001',
            },
          },
        },
      });
    }

    String pair() => write(
      'pair.v',
      '${File(p.join(fixtures, 'top.v')).readAsStringSync()}'
          '${File(p.join(fixtures, 'inc.v')).readAsStringSync()}',
    );

    Future<(Map<String, Object?>, List<String?>)> location(
      List<String> argv,
      FakeElaborator yosys,
      NetLinksAtTop linksAtTop,
    ) async {
      final out = StringBuffer();
      await NetCruxCli(
        reader: NetDesignReader(elaborator: yosys, linksAtTop: linksAtTop),
        telemetry: () => null,
      ).run(<String>[...argv, '--json'], out: out, err: StringBuffer());
      final d = jsonDecode(out.toString()) as Map<String, Object?>;
      expect(d['outcome'], 'completed', reason: '$argv');
      return (
        (d['body']! as Map<String, Object?>)['location']!
            as Map<String, Object?>,
        <String?>[for (final r in yosys.requests) r.topModule],
      );
    }

    /// Every case of the rule, each answer checked against what the rule
    /// says; the problems found, empty when every case holds.
    Future<List<String>> problems(NetLinksAtTop linksAtTop) async {
      final found = <String>[];
      final counter = File(netlist).readAsStringSync();
      final source = pair();

      // The top Yosys would pick anyway: linked, as with no top.
      final (same, sameRuns) = await location(
        <String>['connections', source, 'top.u_inc', '--top', 'top'],
        FakeElaborator.writingByTop(<String?, String>{
          'top': counter,
          null: counter,
        }),
        linksAtTop,
      );
      final sameLink = netCruxLink(
        source,
        kind: McpElementKind.cell,
        name: 'top.u_inc',
      );
      if (same['link'] != sameLink) {
        found.add('same top: link ${same['link']}, not $sameLink');
      }
      if (same['file'] != source) found.add('same top: file ${same['file']}');
      // The answer is the one at the top given; the run with none only
      // decides the link.
      if (sameRuns.join(',') != 'top,null') {
        found.add('same top: Yosys ran at $sameRuns');
      }

      // Another top than the one Yosys picks: a link would open the design
      // at `top`, not the `inc` this answer is about.
      final (other, otherRuns) = await location(
        <String>['connections', source, 'inc.y', '--top', 'inc'],
        FakeElaborator.writingByTop(<String?, String>{
          'inc': incAlone(),
          null: counter,
        }),
        linksAtTop,
      );
      if (other['link'] != null) {
        found.add('another top: link ${other['link']}');
      }
      if (otherRuns.join(',') != 'inc,null') {
        found.add('another top: Yosys ran at $otherRuns');
      }

      // A filelist of that one file: no link, and nothing more run.
      final f = write('pair.f', '$source\n');
      final (listed, listedRuns) = await location(
        <String>['connections', f, 'top.u_inc', '--top', 'top'],
        FakeElaborator.writingByTop(<String?, String>{
          'top': counter,
          null: counter,
        }),
        linksAtTop,
      );
      if (listed['link'] != null) {
        found.add('filelist: link ${listed['link']}');
      }
      if (listedRuns.join(',') != 'top') {
        found.add('filelist: Yosys ran at $listedRuns');
      }

      // A Yosys JSON netlist at the top it marks: linked, Yosys not run.
      final (json, jsonRuns) = await location(
        <String>['connections', netlist, 'top.u_inc', '--top', 'top'],
        FakeElaborator.failing(),
        linksAtTop,
      );
      final jsonLink = netCruxLink(
        netlist,
        kind: McpElementKind.cell,
        name: 'top.u_inc',
      );
      if (json['link'] != jsonLink) {
        found.add('netlist: link ${json['link']}, not $jsonLink');
      }
      if (jsonRuns.isNotEmpty) found.add('netlist: Yosys ran at $jsonRuns');
      return found;
    }

    test('linked only at the top the file elaborates to without one; a '
        'filelist or a netlist as before', () async {
      expect(await problems(netLinksAtTop), isEmpty);
    });

    test('a top Yosys cannot elaborate the file at without one gives no '
        'link', () async {
      // The run with no top fails: nothing shows what a link would open.
      final source = pair();
      final (loc, runs) = await location(
        <String>['connections', source, 'top.u_inc', '--top', 'top'],
        FakeElaborator.writingByTop(<String?, String>{
          'top': File(netlist).readAsStringSync(),
        }),
        netLinksAtTop,
      );
      expect(loc['link'], isNull);
      expect(runs, <String?>['top', null]);
    });

    test('the run with no top is not held: the next call is answered from '
        'the design held, linked', () async {
      final counter = File(netlist).readAsStringSync();
      final yosys = FakeElaborator.writingByTop(<String?, String>{
        'top': counter,
        null: counter,
      });
      final cli = NetCruxCli(
        reader: NetDesignReader(elaborator: yosys),
        telemetry: () => null,
      );
      final source = pair();
      final args = <String>[source, 'top.u_inc', '--top', 'top', '--json'];
      await cli.document('connections', args);
      final again = await cli.document('connections', args);
      expect(yosys.requests.map((r) => r.topModule), <String?>['top', null]);
      final body =
          (jsonDecode(again.render()) as Map<String, Object?>)['body']!
              as Map<String, Object?>;
      expect(
        (body['location']! as Map<String, Object?>)['link'],
        netCruxLink(source, kind: McpElementKind.cell, name: 'top.u_inc'),
      );
    });

    test('netLinksAtTop: the same top, and nothing else', () {
      expect(netLinksAtTop('top', 'top'), isTrue);
      expect(netLinksAtTop('inc', 'top'), isFalse);
      expect(netLinksAtTop('top', null), isFalse);
      expect(netLinksAtTop('Top', 'top'), isFalse);
    });

    test('mutation proof: a rule that links at any top is caught', () async {
      final link = netCruxLink(pair(), kind: McpElementKind.net, name: 'inc.y');
      expect(await problems((top, autoTop) => true), <String>[
        'another top: link $link',
      ]);
    });

    test('mutation proof: the rule before, no link at any top, is '
        'caught', () async {
      final found = await problems((top, autoTop) => false);
      expect(found, hasLength(1));
      expect(found.single, startsWith('same top: link null, not '));
    });
  });

  group('why a design has no links', () {
    // One `link.unavailable` warning per answer says why, once, for each
    // reason; a design that gets links gets no warning.
    final counter = File(netlist).readAsStringSync();

    Future<List<Map<String, Object?>>> links(
      List<String> argv, {
      FakeElaborator? yosys,
    }) async {
      final d = await doc(
        argv,
        yosys: yosys ?? FakeElaborator.writing(netlist),
      );
      expect(d['outcome'], 'completed', reason: '$argv');
      return <Map<String, Object?>>[
        for (final x in d['diagnostics']! as List<Object?>)
          if ((x! as Map<String, Object?>)['code'] == 'link.unavailable')
            x as Map<String, Object?>,
      ];
    }

    test(
      'several sources: one warning, naming the reason and the fix',
      () async {
        final w = await links(<String>[
          'search',
          p.join(fixtures, 'top.v'),
          p.join(fixtures, 'inc.v'),
          'q_reg',
        ]);
        expect(w, hasLength(1));
        expect(w.single['severity'], 'warning');
        expect(w.single['message'], contains('several source files'));
        expect(w.single['fix'], contains('write_json'));
      },
    );

    test('a filelist: one warning', () async {
      final f = write(
        'd.f',
        '${p.join(fixtures, 'top.v')}\n${p.join(fixtures, 'inc.v')}\n',
      );
      final w = await links(<String>['info', f]);
      expect(w, hasLength(1));
      expect(w.single['message'], contains('filelist'));
    });

    test('a manifest of sources: one warning', () async {
      final m = write(
        'd.crux-project',
        'version: 1\ndesign:\n  top: top\n  sources:\n'
            '    - ${p.join(fixtures, 'top.v')}\n'
            '    - ${p.join(fixtures, 'inc.v')}\n',
      );
      final w = await links(<String>['search', m, 'u_inc']);
      expect(w, hasLength(1));
      expect(w.single['message'], contains('.crux-project'));
    });

    test('one source with another top than the one Yosys picks: one '
        'warning', () async {
      final source = write(
        'pair.v',
        '${File(p.join(fixtures, 'top.v')).readAsStringSync()}'
            '${File(p.join(fixtures, 'inc.v')).readAsStringSync()}',
      );
      // At `--top inc` Yosys keeps `inc` alone and marks it; with no top it
      // picks `top`, which is what a link would open.
      final json = jsonDecode(counter) as Map<String, Object?>;
      final inc =
          (json['modules']! as Map<String, Object?>)['inc']!
              as Map<String, Object?>;
      final incAlone = jsonEncode(<String, Object?>{
        'modules': <String, Object?>{
          'inc': <String, Object?>{
            ...inc,
            'attributes': <String, Object?>{
              ...inc['attributes']! as Map<String, Object?>,
              'top': '00000000000000000000000000000001',
            },
          },
        },
      });
      final w = await links(
        <String>['info', source, '--top', 'inc'],
        yosys: FakeElaborator.writingByTop(<String?, String>{
          'inc': incAlone,
          null: counter,
        }),
      );
      expect(w, hasLength(1));
      expect(w.single['message'], contains('--top'));
    });

    test('a Yosys JSON netlist, and one source at no top or at its own '
        'top, get no warning', () async {
      expect(await links(<String>['info', netlist]), isEmpty);
      final source = write(
        'top.v',
        File(p.join(fixtures, 'top.v')).readAsStringSync(),
      );
      expect(await links(<String>['info', source]), isEmpty);
      expect(
        await links(
          <String>['info', source, '--top', 'top'],
          yosys: FakeElaborator.writingByTop(<String?, String>{
            'top': counter,
            null: counter,
          }),
        ),
        isEmpty,
      );
    });
  });

  group('the top module', () {
    String untopped() => write(
      'n.json',
      File(netlist).readAsStringSync().replaceFirst(
        '"top": "00000000000000000000000000000001",',
        '',
      ),
    );

    test('a netlist that marks none needs --top', () async {
      final d = await doc(<String>['info', untopped()]);
      expect(d['outcome'], 'input_error');
      expect(codes(d), <String>['design.no_top']);
    });

    test('given one, it is read rooted there, and carries no link', () async {
      final d = await doc(<String>[
        'connections',
        untopped(),
        'n',
        '--top',
        'top',
      ]);
      expect(d['outcome'], 'completed');
      expect(codes(d), <String>['link.unavailable']);
      final body = d['body']! as Map<String, Object?>;
      expect(body['path'], 'top.n');
      expect((body['location']! as Map<String, Object?>)['link'], isNull);
    });

    test('one the netlist does not have, or another than it marks', () async {
      expect(
        codes(await doc(<String>['info', netlist, '--top', 'nope'])),
        <String>[
          'design.top_not_found',
        ],
      );
      expect(
        codes(await doc(<String>['info', netlist, '--top', 'inc'])),
        <String>[
          'design.top_mismatch',
        ],
      );
    });
  });

  group('the designs a server holds', () {
    test('a design read once is not elaborated again', () async {
      final yosys = FakeElaborator.writing(netlist);
      final cli = NetCruxCli(
        reader: NetDesignReader(elaborator: yosys),
        telemetry: () => null,
      );
      final design = <String>[p.join(fixtures, 'design.f')];
      await cli.document('info', <String>[...design, '--json']);
      await cli.document('search', <String>[...design, 'a', '--json']);
      expect(yosys.requests, hasLength(1));
    });

    test('two are held; the third evicts the oldest', () async {
      final reader = NetDesignReader(
        elaborator: FakeElaborator.writing(netlist),
      );
      final a = write('a.json', File(netlist).readAsStringSync());
      final b = write('b.json', '${File(netlist).readAsStringSync()} ');
      final c = write('c.json', '${File(netlist).readAsStringSync()}  ');
      for (final f in <String>[a, b, c]) {
        await reader.read(await resolveNetDesign(<String>[f]));
      }
      expect(reader.heldKeys, hasLength(2));
      final input = await resolveNetDesign(<String>[a]);
      final first = netDesignHeldKey(input, netDesignFingerprint(input)!);
      expect(reader.heldKeys, isNot(contains(first)));
    });

    test('a file that changes is read again', () async {
      final yosys = FakeElaborator.writing(netlist);
      final reader = NetDesignReader(elaborator: yosys);
      final source = write('top.v', 'module top; endmodule\n');
      await reader.read(await resolveNetDesign(<String>[source]));
      File(source).writeAsStringSync('module top; wire w; endmodule\n');
      await reader.read(await resolveNetDesign(<String>[source]));
      expect(yosys.requests, hasLength(2));
    });

    test('two same-bytes sources in different directories are two '
        'designs, with one fingerprint', () async {
      final yosys = FakeElaborator.writing(netlist);
      final reader = NetDesignReader(elaborator: yosys);
      final a = write(p.join('a', 'top.v'), 'module top; endmodule\n');
      final b = write(p.join('b', 'top.v'), 'module top; endmodule\n');
      final inA = await resolveNetDesign(<String>[a]);
      final inB = await resolveNetDesign(<String>[b]);
      // The fingerprint names files by base name, so a design keeps it when
      // it moves; the key the reader holds it under does not.
      expect(
        netDesignFingerprint(inA)!.value,
        netDesignFingerprint(inB)!.value,
      );
      expect(
        netDesignHeldKey(inA, netDesignFingerprint(inA)!),
        isNot(netDesignHeldKey(inB, netDesignFingerprint(inB)!)),
      );
      await reader.read(inA);
      await reader.read(inB);
      expect(yosys.requests, hasLength(2));
      expect(reader.heldKeys, hasLength(2));
    });

    test('another top is another design, with one note fingerprint', () async {
      final source = write('top.v', 'module top; endmodule\n');
      final inA = await resolveNetDesign(<String>[source], top: 'a');
      final inB = await resolveNetDesign(<String>[source], top: 'b');
      // A different top elaborates a different design: the document's
      // fingerprint and the reader's key tell them apart.
      expect(
        netDesignFingerprint(inA)!.value,
        isNot(netDesignFingerprint(inB)!.value),
      );
      expect(
        netDesignHeldKey(inA, netDesignFingerprint(inA)!),
        isNot(netDesignHeldKey(inB, netDesignFingerprint(inB)!)),
      );
      // A review note compares on the files alone, as the app stamps it.
      expect(
        netDesignNoteFingerprint(inA)!.value,
        netDesignNoteFingerprint(inB)!.value,
      );
      expect(
        netDesignNoteFingerprint(inA)!.value,
        netDesignFingerprint(await resolveNetDesign(<String>[source]))!.value,
      );
    });

    test('another include directory is another design', () async {
      final yosys = FakeElaborator.writing(netlist);
      final reader = NetDesignReader(elaborator: yosys);
      final source = write('top.v', 'module top; endmodule\n');
      final one = write('one.f', '+incdir+inc1\n$source\n');
      final two = write('two.f', '+incdir+inc2\n$source\n');
      final inOne = await resolveNetDesign(<String>[one]);
      final inTwo = await resolveNetDesign(<String>[two]);
      expect(
        netDesignHeldKey(inOne, netDesignFingerprint(inOne)!),
        isNot(netDesignHeldKey(inTwo, netDesignFingerprint(inTwo)!)),
      );
      await reader.read(inOne);
      await reader.read(inOne);
      expect(yosys.requests, hasLength(1));
      await reader.read(inTwo);
      expect(yosys.requests, hasLength(2));
      expect(yosys.requests.last.includePaths, <String>[
        p.join(dir.path, 'inc2'),
      ]);
    });

    test('a header the design includes that changes is read again, though '
        'the fingerprint stays', () async {
      final header = write(p.join('inc', 'defs.vh'), '`define W 4\n');
      final source = write('top.v', '`include "defs.vh"\nmodule top;\n');
      // Yosys names the header it read in the `src` of what it declares, as
      // a JSON string: on Windows every `\` of the path is written `\\`.
      // Unescaped, `C:\Users\...\netcrux_design_...` is not JSON (`\U`) or
      // reads as another path (`\n`), and no design is held.
      final quoted = jsonEncode(header);
      final opening = quoted.substring(0, quoted.length - 1);
      final yosys = FakeElaborator.writing(
        write(
          'elaborated.json',
          File(
            netlist,
          ).readAsStringSync().replaceAll('"inc.v:', '$opening:'),
        ),
      );
      final reader = NetDesignReader(elaborator: yosys);
      final input = await resolveNetDesign(<String>[source]);
      final (first, _, _) = await reader.read(input);
      // The header's path reaches the model as written on disk.
      expect(
        first!.model.modules['inc']!.attributes['src'],
        '$header:1.1-4.10',
      );
      final (again, _, _) = await reader.read(input);
      expect(yosys.requests, hasLength(1));
      expect(identical(first, again), isTrue);

      File(header).writeAsStringSync('`define W 16\n');
      final (edited, _, _) = await reader.read(input);
      expect(yosys.requests, hasLength(2));
      expect(identical(first, edited), isFalse);
      expect(edited!.fingerprint!.value, first.fingerprint!.value);
      // Held again, against the edited header.
      await reader.read(input);
      expect(yosys.requests, hasLength(2));
    });
  });

  group('the files a filelist or manifest names, checked first', () {
    test('each filelist is judged before it is opened', () async {
      final asked = <String>[];
      final refusal = await checkNetDesignNamedFiles(
        <String>[p.join(fixtures, 'escape_nested.f')],
        (path) {
          asked.add(path);
          return path.endsWith('outside.f') ? 'refused $path' : null;
        },
      );
      expect(refusal, 'refused ${p.join(p.dirname(fixtures), 'outside.f')}');
      expect(asked.first, p.join(fixtures, 'escape_nested.f'));
    });

    test('every source, include directory and netlist is judged', () async {
      final asked = <String>[];
      final f = write('d.f', '+incdir+inc\na.v\n');
      final m = write(
        'd.crux-project',
        'version: 1\ndesign:\n  sources:\n    - b.v\nartifacts:\n'
            '  netlist: n.json\n',
      );
      expect(
        await checkNetDesignNamedFiles(<String>[f, m], (path) {
          asked.add(path);
          return null;
        }),
        isNull,
      );
      // The manifest parser resolves its directory's links (/private/var on
      // macOS), so the names are compared.
      expect(
        asked.map(p.basename),
        containsAll(<String>['inc', 'a.v', 'b.v', 'n.json']),
      );
    });
  });
}
