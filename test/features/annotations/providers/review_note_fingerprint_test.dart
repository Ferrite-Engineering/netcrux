// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The design fingerprint a tab stamps on a note (netcrux#112) is what
// `netcrux notes <design> --json` reports as `design.fingerprint` for the
// same files: the expected value comes from the command line's own document,
// never from the provider under test. A source edit changes it once the
// design is read again; a session reopen, which brings back the elaborated
// top as if it had been asked for, does not. `add-note --top` stamps the
// app's value and `notes --top` compares against it: a note compares on the
// files, the defines and only the top a manifest declares.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/project/netcrux_project.dart';
import 'package:netcrux/features/annotations/providers/review_notes_sync.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/headless/note_commands.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:path/path.dart' as p;

import '../../../headless/support/fake_elaborator.dart';

/// The tab's design reads as nothing: no Yosys runs, and a reload is an
/// invalidation like the app's.
class _NoDesign extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => null;
}

/// The `--json` document of `netcrux <argv>`, the design elaborated to
/// `spec/fixtures/counter.json` (modules `top`, with cell `q_reg`, and `inc`).
Future<Map<String, Object?>> _cli(List<String> argv) async {
  final cli = NetCruxCli(
    commands: <NetCommand>[...openCoreNetCommands(), ...openCoreNoteCommands()],
    reader: NetDesignReader(
      elaborator: FakeElaborator.writing(
        p.join('spec', 'fixtures', 'counter.json'),
      ),
    ),
    telemetry: () => null,
  );
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await cli.run(<String>[...argv, '--json'], out: out, err: err);
  expect(code, 0, reason: '$out$err');
  return jsonDecode(out.toString()) as Map<String, Object?>;
}

/// The fingerprint `netcrux add-note <design> <extra> --target top.q_reg`
/// stamps in the note file it writes.
Future<String?> _addNoteStamp(List<String> design, List<String> extra) async {
  final doc = await _cli(<String>[
    'add-note',
    ...design,
    ...extra,
    '--target',
    'top.q_reg',
    '--text',
    'hi',
  ]);
  final written = (doc['body']! as Map<String, Object?>)['written']! as String;
  return decodeReviewNote(File(written).readAsStringSync()).designFingerprint;
}

/// `same_design` of every note `netcrux notes <design> <extra>` lists.
Future<List<Object?>> _sameDesign(
  List<String> design,
  List<String> extra,
) async {
  final doc = await _cli(<String>['notes', ...design, ...extra]);
  final notes =
      (doc['body']! as Map<String, Object?>)['notes']! as List<Object?>;
  return <Object?>[
    for (final n in notes) (n! as Map<String, Object?>)['same_design'],
  ];
}

/// `design.fingerprint.value` of `netcrux notes <design> --json`.
Future<String> _cliFingerprint(List<String> design) async {
  final doc = await _cli(<String>['notes', ...design]);
  final fingerprint =
      (doc['design']! as Map<String, Object?>)['fingerprint']!
          as Map<String, Object?>;
  return fingerprint['value']! as String;
}

void main() {
  late Directory dir;
  late String source;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('netcrux_note_fingerprint_');
    source = p.join(dir.path, 'cpu.v');
    File(source).writeAsStringSync(
      'module top(input a, output y);\n  assign y = a;\nendmodule\n',
    );
  });

  tearDown(() => dir.deleteSync(recursive: true));

  ProviderContainer tab() {
    final container = ProviderContainer(
      overrides: <Override>[loadedNetlistProvider.overrideWith(_NoDesign.new)],
    );
    addTearDown(container.dispose);
    container
        .read(currentProjectProvider.notifier)
        .setProject(NetcruxProject.create(sourceFiles: <String>[source]));
    container.listen(reviewNoteDesignFingerprintProvider, (_, _) {});
    return container;
  }

  Future<String?> stamp(ProviderContainer t) =>
      t.read(reviewNoteDesignFingerprintProvider.future);

  test('equals the command line for the same source', () async {
    final t = tab();
    expect(await stamp(t), await _cliFingerprint(<String>[source]));
  });

  test('a source edit changes it once the design is read again, to the '
      "command line's new value", () async {
    final t = tab();
    final before = await stamp(t);
    File(
      source,
    ).writeAsStringSync('// edited\n', mode: FileMode.append, flush: true);
    // The source watch's reload.
    t.invalidate(loadedNetlistProvider);
    final after = await stamp(t);
    expect(after, isNot(before));
    expect(after, await _cliFingerprint(<String>[source]));
  });

  test('a session reopen, which restores the elaborated top, leaves it as '
      'it was', () async {
    final t = tab();
    final fresh = await stamp(t);
    t
        .read(currentProjectProvider.notifier)
        .setProject(
          NetcruxProject.create(
            sourceFiles: <String>[source],
            topModule: 'top',
          ),
        );
    expect(await stamp(t), fresh);
  });

  test('a filelist is resolved as the command line resolves it', () async {
    final filelist = p.join(dir.path, 'cpu.f');
    File(filelist).writeAsStringSync('+define+WIDTH=4\n$source\n');
    expect(
      await netDesignFingerprintForApp(
        anchor: filelist,
        sources: <String>[source],
        defines: const <String, String>{'WIDTH': '4'},
      ),
      await _cliFingerprint(<String>[filelist]),
    );
  });

  group('a top asked for on the command line', () {
    test('add-note --top on sources stamps what the app stamps', () async {
      expect(
        await _addNoteStamp(<String>[source], <String>['--top', 'top']),
        await netDesignFingerprintForApp(
          anchor: source,
          sources: <String>[source],
          defines: const <String, String>{},
        ),
      );
    });

    test('notes --top on sources finds a note written without a top the '
        'same design', () async {
      // Stamped as the app stamps it: the existing tests pin that
      // `add-note` without --top and the app agree.
      await _addNoteStamp(<String>[source], const <String>[]);
      expect(
        await _sameDesign(<String>[source], <String>['--top', 'top']),
        <Object?>[true],
      );
    });

    test('add-note --top on a filelist stamps what the app stamps', () async {
      final filelist = p.join(dir.path, 'cpu.f');
      File(filelist).writeAsStringSync('+define+WIDTH=4\n$source\n');
      expect(
        await _addNoteStamp(<String>[filelist], <String>['--top', 'top']),
        await netDesignFingerprintForApp(
          anchor: filelist,
          sources: <String>[source],
          defines: const <String, String>{'WIDTH': '4'},
        ),
      );
      expect(
        await _sameDesign(<String>[filelist], const <String>[]),
        <Object?>[true],
      );
    });

    test('a manifest compares on its own top, whatever --top is', () async {
      final manifest = p.join(dir.path, 'cpu.crux-project');
      File(manifest).writeAsStringSync(
        'version: 1\ndesign:\n  top: top\n  sources:\n    - $source\n',
      );
      final app = await netDesignFingerprintForApp(
        anchor: manifest,
        sources: <String>[source],
        defines: const <String, String>{},
      );
      // --top naming the declared top.
      expect(
        await _addNoteStamp(<String>[manifest], <String>['--top', 'top']),
        app,
      );
      expect(
        await _sameDesign(<String>[manifest], <String>['--top', 'top']),
        <Object?>[true],
      );
      // --top naming another module (the fake Yosys here always marks `top`,
      // so this is read at the input, before elaboration): the note's
      // fingerprint is still the app's.
      expect(
        netDesignNoteFingerprint(
          await resolveNetDesign(<String>[manifest], top: 'inc'),
        )?.value,
        app,
      );
      // The declared top is part of it: a manifest declaring another top is
      // another design.
      final other = p.join(dir.path, 'other.crux-project');
      File(other).writeAsStringSync(
        'version: 1\ndesign:\n  top: inc\n  sources:\n    - $source\n',
      );
      expect(
        await netDesignFingerprintForApp(
          anchor: other,
          sources: <String>[source],
          defines: const <String, String>{},
        ),
        isNot(app),
      );
    });
  });
}
