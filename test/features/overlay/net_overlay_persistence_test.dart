// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Overlay files persist by path: the `.netcrux` session writes `overlays`,
// the workspace's tab payload writes `overlayFiles`, each only when there is
// one, and both read back what they wrote.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/session/netcrux_session.dart';
import 'package:netcrux/domain/models/workspace/netcrux_tab_payload.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_codec.dart';

NetcruxSession _session(List<String> overlays) => NetcruxSession(
  version: NetcruxSession.currentVersion,
  sourceFilePaths: const <String>['/d/top.v'],
  topModule: 'top',
  scopePath: const <String>[],
  zoom: 1,
  panX: 0,
  panY: 0,
  selectionJson: null,
  overlayMode: null,
  expandedScopeKeys: const <String>[],
  overlayFiles: overlays,
);

void main() {
  group('the session', () {
    test('writes overlays only when there are some, and reads them back', () {
      final json = _session(const <String>['/r/a.json', '/r/b.json']).toJson();
      expect(json['overlays'], <String>['/r/a.json', '/r/b.json']);
      final back = NetcruxSession.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, Object?>,
      );
      expect(back.overlayFiles, <String>['/r/a.json', '/r/b.json']);
      expect(back, _session(const <String>['/r/a.json', '/r/b.json']));
      expect(
        _session(const <String>[]).toJson().containsKey('overlays'),
        isFalse,
      );
    });

    test('a session written before overlays reads as none', () {
      final json = _session(const <String>[]).toJson();
      expect(NetcruxSession.fromJson(json).overlayFiles, isEmpty);
    });
  });

  group('the tab payload', () {
    const codec = NetcruxWorkspaceCodec();

    test('round-trips overlayFiles and omits an empty list', () {
      const payload = NetcruxTabPayload(
        sourceFiles: <String>['/d/top.v'],
        overlayFiles: <String>['/r/a.json'],
      );
      final json = codec.payloadToJson(payload);
      expect(json['overlayFiles'], <String>['/r/a.json']);
      expect(codec.payloadFromJson(json), payload);
      expect(
        codec
            .payloadToJson(payload.copyWith(clearOverlayFiles: true))
            .containsKey('overlayFiles'),
        isFalse,
      );
    });

    test('a non-list or a non-string entry is a format error', () {
      expect(
        () => codec.payloadFromJson(<String, Object?>{
          'sourceFiles': <String>[],
          'overlayFiles': 'a.json',
        }),
        throwsFormatException,
      );
      expect(
        () => codec.payloadFromJson(<String, Object?>{
          'sourceFiles': <String>[],
          'overlayFiles': <Object?>[3],
        }),
        throwsFormatException,
      );
    });
  });
}
