// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The overlay file reader: the native shape and the other viewer's style
// file read into the same items, and every malformed file refused naming the
// line of its problem. Expected lines are counted by hand in each literal.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';

/// The line [parseNetOverlay] names for [text].
int _lineOf(String text) {
  try {
    parseNetOverlay(text);
  } on NetOverlayFormatException catch (e) {
    return e.line;
  }
  fail('$text was read');
}

/// The message [parseNetOverlay] gives for [text].
String _messageOf(String text) {
  try {
    parseNetOverlay(text);
  } on NetOverlayFormatException catch (e) {
    return e.toString();
  }
  fail('$text was read');
}

void main() {
  group('the native shape', () {
    test('reads every field of an item', () {
      final doc = parseNetOverlay('''
{
  "version": 1,
  "source": "eqy run",
  "items": [
    {"kind": "cell", "path": "top.q_reg", "color": "#d62728",
     "width": 2, "fill": "#d6272840", "label": "FSM",
     "severity": "error", "message": "not equivalent"},
    {"kind": "net", "path": "top.n", "bit": 1, "color": "#00FF00"}
  ]
}
''');
      expect(doc.styleFile, isFalse);
      expect(doc.source, 'eqy run');
      expect(doc.items, hasLength(2));
      final cell = doc.items[0];
      expect(cell.number, 1);
      expect(cell.line, 5);
      expect(cell.kind, NetOverlayKind.cell);
      expect(cell.path, 'top.q_reg');
      expect(cell.color, 0xffd62728);
      expect(cell.width, 2.0);
      expect(cell.fill, 0x40d62728);
      expect(cell.label, 'FSM');
      expect(cell.severity, NetOverlaySeverity.error);
      expect(cell.message, 'not equivalent');
      final net = doc.items[1];
      expect(net.line, 8);
      expect(net.kind, NetOverlayKind.net);
      expect(net.bit, 1);
      expect(net.color, 0xff00ff00);
    });

    test('ignores fields it does not know, and takes an empty list', () {
      final doc = parseNetOverlay(
        '{"version": 1, "tool": {"name": "x"}, "items": [ '
        '{"kind": "pin", "path": "top.q_reg.D", "label": "D", "extra": 3}]}',
      );
      expect(doc.items.single.kind, NetOverlayKind.pin);
      expect(
        parseNetOverlay('{"version": 1, "items": []}').items,
        isEmpty,
      );
    });
  });

  group('a malformed file names its line', () {
    test('text that is not JSON, at the line the reader stopped', () {
      expect(_lineOf('{\n  "version": 1,\n  "items": [\n    {,\n  ]\n}'), 4);
      expect(_lineOf(''), 1);
      expect(_lineOf('{"version": 1, "items": []}\n\nx'), 3);
      expect(_messageOf('{\n"a": tru}'), startsWith('line 2: not JSON'));
    });

    test('an integer too large to read, at its line', () {
      // 20 digits: past the largest 64-bit integer (19 digits).
      const text =
          '{\n  "version": 1,\n  "items": [\n'
          '    {"kind": "net", "path": "top.n",\n'
          '     "bit": 99999999999999999999}\n  ]\n}';
      expect(_lineOf(text), 5);
      expect(_messageOf(text), contains('too large'));
      // The same in a style-file target's bit select, at the target.
      const style =
          '[\n  {"kind": "term", "color": "#000000",\n'
          '   "target": "u1:A[99999999999999999999]"}\n]';
      expect(_lineOf(style), 3);
      expect(_messageOf(style), contains('too large'));
    });

    test(r'a \u escape that is not exactly four hex digits, at its line', () {
      expect(
        _lineOf('{\n  "version": 1,\n  "items": [],\n  "source": "\\u-001"\n}'),
        4,
      );
      expect(
        _lineOf('{\n  "source": "\\u+0041",\n  "version": 1, "items": []}'),
        2,
      );
      expect(
        _lineOf('{\n  "source": "\\u00g1", "version": 1, "items": []}'),
        2,
      );
    });

    test('a version other than 1', () {
      expect(_lineOf('{\n  "version": 2,\n  "items": []\n}'), 2);
      expect(
        _messageOf('{"version": 2, "items": []}'),
        contains('newer than this NetCrux reads'),
      );
      expect(_lineOf('{\n"version": "1", "items": []}'), 2);
    });

    test('a field of the wrong type or out of range, at the field', () {
      const head = '{\n  "version": 1,\n  "items": [\n';
      expect(
        _lineOf(
          '$head    {"kind": "cell", "path": "top.a",\n'
          '     "width": -1}\n  ]\n}',
        ),
        5,
      );
      expect(
        _messageOf('$head    {"kind": "cell", "path": "top.a", "width": 17}]}'),
        'line 4: "width" is 17, expected a number above 0 and at most 16',
      );
      expect(
        _lineOf(
          '$head    {"kind": "cell", "path": "top.a",\n\n'
          '     "color": "red"}]}',
        ),
        6,
      );
      expect(
        _lineOf(
          '$head    {"kind": "net", "path": "top.a", "bit": -2,\n'
          '"color": "#000000"}]}',
        ),
        4,
      );
      expect(
        _lineOf(
          '$head    {"kind": "cell", "path": "top.a",\n'
          '     "severity": "fatal"}]}',
        ),
        5,
      );
    });

    test('a missing kind or path, at the item', () {
      const head = '{\n  "version": 1,\n  "items": [\n';
      expect(_lineOf('$head\n    {"path": "top.a", "color": "#000000"}]}'), 5);
      expect(
        _messageOf('$head    {"kind": "cell", "color": "#000000"}]}'),
        'line 4: item 1 has no "path"',
      );
      expect(_lineOf('{"version": 1}'), 1);
    });

    test('an unknown kind', () {
      expect(
        _messageOf(
          '{"version": 1, "items": [{"kind": "wire", "path": "a", '
          '"color": "#000000"}]}',
        ),
        contains('"kind" is "wire"'),
      );
    });

    test('a fill on a net and a bit on a cell, which could not be drawn', () {
      expect(
        _messageOf(
          '{"version": 1, "items": [\n{"kind": "net", "path": "top.n",\n'
          '"fill": "#ff000040"}]}',
        ),
        'line 3: "fill" tints a cell, and item 1 is a net',
      );
      expect(
        _lineOf(
          '{"version": 1, "items": [\n{"kind": "cell", "path": "top.q",\n'
          '"bit": 0, "color": "#000000"}]}',
        ),
        3,
      );
    });

    test('an item that shows nothing', () {
      expect(
        _messageOf(
          '{"version": 1, "items": [\n\n'
          '  {"kind": "cell", "path": "top.q", "message": "only words"}]}',
        ),
        startsWith('line 3: item 1 sets none of'),
      );
    });
  });

  group("the other viewer's style file (no version)", () {
    test('reads the shapes its README documents', () {
      final doc = parseNetOverlay('''
{"items": [
  {"kind": "net", "target": "en", "color": "#ff7f0e", "width": 3, "label": "en"},
  {"kind": "net", "target": "u_ctrl/en_reg:Q", "color": "#1f77b4", "width": 2.5},
  {"kind": "net", "target": [["u_core", "u_alu"], "A", 3], "color": "#2ca02c"},
  {"kind": "instance", "target": "u_core/u_alu", "fill": "#2ca02c55", "label": "ALU"},
  {"kind": "term", "path": ["u_ctrl", "en_reg"], "terminal": "CE", "color": "#d62728"},
  {"target": ["u1", "u2"], "color": "#000000"},
  {"kind": "term", "target": "u1/u2:A[3]", "color": "#000000"},
  {"kind": "term", "target": [[], "en"], "color": "#000000"}
]}
''');
      expect(doc.styleFile, isTrue);
      final items = doc.items;
      expect(items.every((i) => i.fromTop), isTrue);
      expect(
        <(NetOverlayKind, String, int?)>[
          for (final i in items) (i.kind, i.path, i.bit),
        ],
        <(NetOverlayKind, String, int?)>[
          (NetOverlayKind.net, 'en', null),
          (NetOverlayKind.net, 'u_ctrl.en_reg.Q', null),
          (NetOverlayKind.net, 'u_core.u_alu.A', 3),
          (NetOverlayKind.cell, 'u_core.u_alu', null),
          (NetOverlayKind.pin, 'u_ctrl.en_reg.CE', null),
          (NetOverlayKind.cell, 'u1.u2', null),
          (NetOverlayKind.pin, 'u1.u2.A', 3),
          (NetOverlayKind.pin, 'en', null),
        ],
      );
      expect(items[3].fill, 0x552ca02c);
      expect(items[1].width, 2.5);
    });

    test('a bare list', () {
      final doc = parseNetOverlay(
        '[{"kind": "instance", "target": "u1", "color": "#000000"}]',
      );
      expect(doc.styleFile, isTrue);
      expect(doc.items.single.path, 'u1');
    });

    test('instance ids mark the item unreadable, not the file malformed', () {
      final doc = parseNetOverlay(
        '{"items": [{"kind": "instance", "id_path": [3, 7], '
        '"color": "#000000"}]}',
      );
      expect(doc.items.single.unreadable, contains('by id'));
    });

    test('an unknown kind names its line', () {
      expect(
        _lineOf(
          '{"items": [\n{"kind": "wire", "target": "a",\n'
          '"color": "#000000"}]}',
        ),
        2,
      );
    });
  });
}
