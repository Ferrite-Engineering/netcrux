// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/features/overlay/providers/net_overlay_providers.dart';
import 'package:netcrux/services/remote/cxp/cxp_inbound_handler.dart';
import 'package:netcrux/services/remote/cxp/cxp_workspace_link.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/telemetry_test_overrides.dart';

/// `request_open_artifact` with `kind: "overlay"` (CXP §9.10.2): a peer
/// hands NetCrux another tool's findings. Only the message's path is
/// considered, held to the floor (absolute, well formed) and to being a file
/// before it is read, then loaded into the active tab as Load Overlay…
/// loads one. Reasons never repeat the path.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  const peer = PeerIdentity(
    peerId: 'scripted-peer',
    productName: 'lintcrux',
    productVersion: '0.0.0-test',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    dir = Directory.systemTemp.createTempSync('cxp_overlay_');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  ({NetcruxCxpRequestHandler handler, ProviderContainer tab}) boot({
    bool withTab = true,
  }) {
    final root = ProviderContainer(
      overrides: <Override>[...netcruxTelemetryTestOverrides()],
    );
    addTearDown(root.dispose);
    final tab = ProviderContainer(
      parent: root,
      overrides: [
        netOverlayFilesProvider.overrideWith(NetOverlayFilesNotifier.new),
      ],
    );
    addTearDown(tab.dispose);
    final handler = NetcruxCxpRequestHandler(
      rootContainer: root,
      activeTabContainerLookup: () => withTab ? tab : null,
    );
    addTearDown(handler.dispose);
    return (handler: handler, tab: tab);
  }

  Future<({bool honored, String? reason})> ask(
    NetcruxCxpRequestHandler handler,
    String? path,
  ) async {
    final result = await handler.openArtifact(
      RequestOpenArtifact(
        designId: 'd1',
        artifactKind: kCxpOverlayArtifactKind,
        path: path,
      ),
      peer,
    );
    return (honored: result.honored, reason: result.reason);
  }

  File overlay(String name, String text) =>
      File(p.join(dir.path, name))..writeAsStringSync(text);

  test('an overlay file is loaded into the active tab', () async {
    final file = overlay(
      'lint.json',
      '{"version": 1, "items": [{"kind": "cell", "path": "top.q_reg", '
          '"severity": "warning"}]}',
    );
    final env = boot();
    final ack = await ask(env.handler, file.path);
    expect(ack, (honored: true, reason: null));
    expect(env.tab.read(netOverlayFilesProvider.notifier).paths, [file.path]);
  });

  test('a relative path is refused by the floor, nothing read', () async {
    overlay('lint.json', '{"version": 1, "items": []}');
    final env = boot();
    final ack = await ask(env.handler, 'lint.json');
    expect(ack.honored, isFalse);
    expect(ack.reason, isNotNull);
    expect(ack.reason, isNot(contains('lint.json')));
    expect(env.tab.read(netOverlayFilesProvider), isEmpty);
  });

  test('a path padded with white space or holding a NUL is refused', () async {
    final file = overlay('lint.json', '{"version": 1, "items": []}');
    final env = boot();
    for (final path in <String>[' ${file.path}', '${file.path}\u0000x']) {
      final ack = await ask(env.handler, path);
      expect(ack.honored, isFalse, reason: path);
      expect(ack.reason, isNot(contains(dir.path)));
    }
    expect(env.tab.read(netOverlayFilesProvider), isEmpty);
  });

  test('no path, a missing file and a directory are refused', () async {
    final env = boot();
    expect((await ask(env.handler, null)).reason, 'no overlay path was sent');
    expect(
      (await ask(env.handler, p.join(dir.path, 'none.json'))).reason,
      'the overlay is not a file here',
    );
    expect(
      (await ask(env.handler, dir.path)).reason,
      'the overlay is not a file here',
    );
  });

  test(
    'a malformed overlay is refused naming the line, not the path',
    () async {
      final file = overlay(
        'bad.json',
        '{"version": 1,\n "items": [\n  {"kind": "cell"}]}',
      );
      final env = boot();
      final ack = await ask(env.handler, file.path);
      expect(ack.honored, isFalse);
      expect(ack.reason, 'the overlay does not follow the format at line 3');
      expect(env.tab.read(netOverlayFilesProvider), isEmpty);
    },
  );

  test(
    "the reason never quotes the file's content, only its line",
    () async {
      // A peer pointing at any local JSON file must not get its values back.
      final file = overlay(
        'config.json',
        '{"version":"s3cret","items":[]}',
      );
      final items = overlay('other.json', '{"version":1,"items":"t0ken"}');
      final env = boot();
      for (final f in <File>[file, items]) {
        final ack = await ask(env.handler, f.path);
        expect(ack.honored, isFalse);
        expect(ack.reason, 'the overlay does not follow the format at line 1');
        expect(ack.reason, isNot(contains('s3cret')));
        expect(ack.reason, isNot(contains('t0ken')));
      }
      // A file that is not UTF-8 is refused without a line.
      final binary = File(p.join(dir.path, 'bin.json'))
        ..writeAsBytesSync(<int>[0xff, 0xfe, 0x00, 0x22]);
      expect(
        (await ask(env.handler, binary.path)).reason,
        'the overlay could not be read',
      );
      expect(env.tab.read(netOverlayFilesProvider), isEmpty);
    },
  );

  test('with no active tab the overlay is declined', () async {
    final file = overlay('lint.json', '{"version": 1, "items": []}');
    final env = boot(withTab: false);
    expect((await ask(env.handler, file.path)).reason, 'No active tab');
  });
}
