// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The design fingerprint a tab stamps on a note (netcrux#112) is what
// `netcrux notes <design> --json` reports as `design.fingerprint` for the
// same files: the expected value comes from the command line's own document,
// never from the provider under test. A source edit changes it once the
// design is read again; a session reopen, which brings back the elaborated
// top as if it had been asked for, does not.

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
import 'package:path/path.dart' as p;

import '../../../headless/support/fake_elaborator.dart';

/// The tab's design reads as nothing: no Yosys runs, and a reload is an
/// invalidation like the app's.
class _NoDesign extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => null;
}

/// `design.fingerprint.value` of `netcrux notes <design> --json`.
Future<String> _cliFingerprint(List<String> design) async {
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
  final code = await cli.run(
    <String>[
      'notes',
      ...design,
      '--json',
    ],
    out: out,
    err: err,
  );
  expect(code, 0, reason: '$out$err');
  final doc = jsonDecode(out.toString()) as Map<String, Object?>;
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
}
