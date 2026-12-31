// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The overlay file: another tool's findings, as items naming a cell, pin or
/// net of the design with a colour, width, fill, label, severity and
/// message. The format is documented for writers in
/// `docs-site/docs/reference/overlay-format.md`.
///
/// Two shapes are read. The native one carries `"version": 1`. A file with
/// no `version` is read as the style file of another schematic viewer: an
/// object with `items`, or a bare list, whose items name an `instance`,
/// `term` or `net` by `target` or `path` (see [parseNetOverlay]).
///
/// Pure data and a parser, no Flutter: the command line reads overlays too.
library;

import 'package:meta/meta.dart';

/// What an overlay item names.
enum NetOverlayKind {
  /// A cell (an instance) of a scope.
  cell,

  /// A pin of a cell, or a port of a scope's module.
  pin,

  /// A net of a scope, or the net a pin carries.
  net,
}

/// How serious an item's finding is, least first.
enum NetOverlaySeverity {
  /// Information.
  info,

  /// A warning.
  warning,

  /// An error.
  error,
}

/// The overlay format version this build reads and writes.
const int kNetOverlayVersion = 1;

/// The widest stroke an item may ask for, in drawing units.
const double kNetOverlayMaxWidth = 16;

/// The longest label an item may carry.
const int kNetOverlayMaxLabel = 200;

/// One item of an overlay file.
@immutable
class NetOverlayItem {
  /// An item.
  const NetOverlayItem({
    required this.number,
    required this.line,
    required this.kind,
    required this.path,
    this.fromTop = false,
    this.bit,
    this.color,
    this.width,
    this.fill,
    this.label,
    this.severity,
    this.message,
    this.unreadable,
  });

  /// Its place in the file's `items`, from 1.
  final int number;

  /// The line of the file it starts on, from 1.
  final int line;

  /// What it names.
  final NetOverlayKind kind;

  /// The hierarchical name, dot-separated (`top.u_cpu.pc_reg`), as written.
  final String path;

  /// Whether [path] is written from just below the top module (the style
  /// file's `u1/u2` form), and so is read only that way.
  final bool fromTop;

  /// The bit, by the index the source declares.
  final int? bit;

  /// The colour, as 32-bit ARGB.
  final int? color;

  /// The stroke width.
  final double? width;

  /// A cell's body tint, as 32-bit ARGB.
  final int? fill;

  /// A tag drawn beside the element.
  final String? label;

  /// The finding's severity.
  final NetOverlaySeverity? severity;

  /// The finding, in words.
  final String? message;

  /// Why the item can name nothing in any design (a style file's instance
  /// ids), or null.
  final String? unreadable;

  /// The item's target as the file names it, for a listing.
  String get described => '${kind.name} $path${bit == null ? '' : ' bit $bit'}';
}

/// A parsed overlay file.
@immutable
class NetOverlayDocument {
  /// A document.
  const NetOverlayDocument({
    required this.items,
    this.source,
    this.styleFile = false,
  });

  /// What wrote it (`source`), when the file says.
  final String? source;

  /// Its items, in file order.
  final List<NetOverlayItem> items;

  /// Whether it was read as the other viewer's style file (no `version`).
  final bool styleFile;
}

/// A file that does not follow the overlay format, at [line] (from 1).
@immutable
class NetOverlayFormatException implements Exception {
  /// The exception.
  const NetOverlayFormatException(this.line, this.message);

  /// The line of the file the problem is on.
  final int line;

  /// What is wrong there.
  final String message;

  @override
  String toString() => 'line $line: $message';
}

/// Reads [text] as an overlay file.
///
/// Throws [NetOverlayFormatException] naming the line of the first problem:
/// text that is not JSON; a `version` other than 1; an item without a kind
/// or a target, with a field of the wrong type or out of range, or with
/// nothing to show. Fields the format does not know are ignored.
NetOverlayDocument parseNetOverlay(String text) {
  final root = _JsonReader(text).document();
  final value = root.value;
  if (value is List<_Node>) return _styleFile(value, root.line, null);
  if (value is! Map<String, _Node>) {
    throw NetOverlayFormatException(
      root.line,
      'an overlay file is a JSON object',
    );
  }
  final version = value['version'];
  if (version == null) {
    return _styleFile(_list(value, 'items', root.line), root.line, value);
  }
  final v = version.value;
  if (v is! int) {
    throw NetOverlayFormatException(
      version.line,
      '"version" is ${_describe(v)}, expected the integer $kNetOverlayVersion',
    );
  }
  if (v != kNetOverlayVersion) {
    throw NetOverlayFormatException(
      version.line,
      v > kNetOverlayVersion
          ? '"version" $v is newer than this NetCrux reads '
                '($kNetOverlayVersion)'
          : '"version" $v is not a version of the format',
    );
  }
  final items = _list(value, 'items', root.line);
  return NetOverlayDocument(
    source: _string(value, 'source'),
    items: <NetOverlayItem>[
      for (final (i, node) in items.indexed) _nativeItem(i + 1, node),
    ],
  );
}

List<_Node> _list(Map<String, _Node> object, String key, int line) {
  final node = object[key];
  if (node == null) {
    throw NetOverlayFormatException(line, 'the file has no "$key" array');
  }
  final value = node.value;
  if (value is! List<_Node>) {
    throw NetOverlayFormatException(
      node.line,
      '"$key" is ${_describe(value)}, expected an array',
    );
  }
  return value;
}

String? _string(Map<String, _Node> object, String key) {
  final node = object[key];
  if (node == null || node.value == null) return null;
  final value = node.value;
  if (value is! String) {
    throw NetOverlayFormatException(
      node.line,
      '"$key" is ${_describe(value)}, expected a string',
    );
  }
  return value;
}

Map<String, _Node> _object(_Node node, int number) {
  final value = node.value;
  if (value is! Map<String, _Node>) {
    throw NetOverlayFormatException(
      node.line,
      'item $number is ${_describe(value)}, expected an object',
    );
  }
  return value;
}

NetOverlayItem _nativeItem(int number, _Node node) {
  final item = _object(node, number);
  final kindNode = item['kind'];
  if (kindNode == null) {
    throw NetOverlayFormatException(node.line, 'item $number has no "kind"');
  }
  final kind = switch (kindNode.value) {
    'cell' => NetOverlayKind.cell,
    'pin' => NetOverlayKind.pin,
    'net' => NetOverlayKind.net,
    final other => throw NetOverlayFormatException(
      kindNode.line,
      '"kind" is ${_describe(other)}, expected "cell", "pin" or "net"',
    ),
  };
  final path = _string(item, 'path');
  if (path == null || path.trim().isEmpty) {
    throw NetOverlayFormatException(
      item['path']?.line ?? node.line,
      'item $number has no "path"',
    );
  }
  return _styled(
    number,
    node.line,
    item,
    kind: kind,
    path: path.trim(),
    bit: _bit(item),
  );
}

int? _bit(Map<String, _Node> item) {
  final node = item['bit'];
  if (node == null || node.value == null) return null;
  final value = node.value;
  if (value is! int || value < 0) {
    throw NetOverlayFormatException(
      node.line,
      '"bit" is ${_describe(value)}, expected a whole number, 0 or more',
    );
  }
  return value;
}

/// The style fields of [item] and its checks, shared by both shapes.
NetOverlayItem _styled(
  int number,
  int line,
  Map<String, _Node> item, {
  required NetOverlayKind kind,
  required String path,
  int? bit,
  bool fromTop = false,
  String? unreadable,
}) {
  final color = _color(item, 'color');
  final fill = _color(item, 'fill');
  final widthNode = item['width'];
  double? width;
  if (widthNode != null && widthNode.value != null) {
    final value = widthNode.value;
    if (value is! num || value <= 0 || value > kNetOverlayMaxWidth) {
      throw NetOverlayFormatException(
        widthNode.line,
        '"width" is ${_describe(value)}, expected a number above 0 and at '
        'most ${kNetOverlayMaxWidth.toInt()}',
      );
    }
    width = value.toDouble();
  }
  final label = _string(item, 'label');
  if (label != null && label.length > kNetOverlayMaxLabel) {
    throw NetOverlayFormatException(
      item['label']!.line,
      '"label" is ${label.length} characters, at most $kNetOverlayMaxLabel',
    );
  }
  final severityNode = item['severity'];
  NetOverlaySeverity? severity;
  if (severityNode != null && severityNode.value != null) {
    severity = switch (severityNode.value) {
      'error' => NetOverlaySeverity.error,
      'warning' => NetOverlaySeverity.warning,
      'info' => NetOverlaySeverity.info,
      final other => throw NetOverlayFormatException(
        severityNode.line,
        '"severity" is ${_describe(other)}, expected "error", "warning" or '
        '"info"',
      ),
    };
  }
  final message = _string(item, 'message');
  if (fill != null && kind != NetOverlayKind.cell) {
    throw NetOverlayFormatException(
      item['fill']!.line,
      '"fill" tints a cell, and item $number is a ${kind.name}',
    );
  }
  if (bit != null && kind == NetOverlayKind.cell) {
    throw NetOverlayFormatException(
      item['bit']?.line ?? line,
      '"bit" selects a bit of a net or a pin, and item $number is a cell',
    );
  }
  if (color == null &&
      width == null &&
      fill == null &&
      (label == null || label.isEmpty) &&
      severity == null) {
    throw NetOverlayFormatException(
      line,
      'item $number sets none of "color", "width", "fill", "label" or '
      '"severity", so it shows nothing',
    );
  }
  return NetOverlayItem(
    number: number,
    line: line,
    kind: kind,
    path: path,
    fromTop: fromTop,
    bit: bit,
    color: color,
    width: width,
    fill: fill,
    label: label == null || label.isEmpty ? null : label,
    severity: severity,
    message: message == null || message.isEmpty ? null : message,
    unreadable: unreadable,
  );
}

final RegExp _hexColor = RegExp(r'^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$');

/// `#rrggbb` or `#rrggbbaa` as 32-bit ARGB, or null when absent.
int? _color(Map<String, _Node> item, String key) {
  final node = item[key];
  if (node == null || node.value == null) return null;
  final value = node.value;
  final match = value is String ? _hexColor.firstMatch(value) : null;
  if (match == null) {
    throw NetOverlayFormatException(
      node.line,
      '"$key" is ${_describe(value)}, expected "#rrggbb" or "#rrggbbaa"',
    );
  }
  final rgb = int.parse(match[1]!, radix: 16);
  final alpha = match[2] == null ? 0xff : int.parse(match[2]!, radix: 16);
  return (alpha << 24) | rgb;
}

// ── The style file ─────────────────────────────────────────────────────

/// A file with no `version`: the other viewer's style file. [items] is its
/// bare list or its `items`.
NetOverlayDocument _styleFile(
  List<_Node> items,
  int line,
  Map<String, _Node>? object,
) => NetOverlayDocument(
  styleFile: true,
  source: object == null ? null : _string(object, 'source'),
  items: <NetOverlayItem>[
    for (final (i, node) in items.indexed) _styleItem(i + 1, node),
  ],
);

NetOverlayItem _styleItem(int number, _Node node) {
  final item = _object(node, number);
  final kindNode = item['kind'];
  final kind = switch (kindNode?.value) {
    null || 'instance' => NetOverlayKind.cell,
    'term' => NetOverlayKind.pin,
    'net' => NetOverlayKind.net,
    final other => throw NetOverlayFormatException(
      kindNode!.line,
      '"kind" is ${_describe(other)}, expected "instance", "term" or "net"',
    ),
  };
  final target = _styleTarget(number, node.line, item, kind);
  return _styled(
    number,
    node.line,
    item,
    kind: kind,
    path: target.path,
    bit: target.bit,
    fromTop: true,
    unreadable: target.unreadable,
  );
}

typedef _Target = ({String path, int? bit, String? unreadable});

/// The target of a style-file item: `target` (a string or a list) or
/// `path` / `id_path` with `terminal` and `bit`.
_Target _styleTarget(
  int number,
  int line,
  Map<String, _Node> item,
  NetOverlayKind kind,
) {
  int? bitOf(_Node? node) {
    if (node == null || node.value == null) return null;
    final value = node.value;
    if (value is! int || value < 0) {
      throw NetOverlayFormatException(
        node.line,
        'the bit is ${_describe(value)}, expected a whole number, 0 or more',
      );
    }
    return value;
  }

  final byIds = item['id_path'];
  if (byIds != null) {
    return (
      path: '(instance ids)',
      bit: null,
      unreadable:
          'it names instances by id, which only the tool that wrote '
          'the file can read; name them instead',
    );
  }
  final target = item['target'];
  final pathNode = item['path'];
  if (target == null && pathNode == null) {
    throw NetOverlayFormatException(
      line,
      'item $number has no "target" or "path"',
    );
  }
  if (target != null && target.value is String) {
    return _textTarget(number, target, kind);
  }
  List<String> instances;
  String? terminal;
  int? bit;
  if (target != null) {
    final parts = target.value;
    if (parts is! List<_Node> || parts.isEmpty) {
      throw NetOverlayFormatException(
        target.line,
        '"target" is ${_describe(parts)}, expected a string or a list',
      );
    }
    if (kind == NetOverlayKind.cell && parts.every((p) => p.value is String)) {
      instances = <String>[for (final p in parts) p.value! as String];
    } else {
      final first = parts.first.value;
      if (first is List<_Node> && first.any((n) => n.value is int)) {
        return (
          path: '(instance ids)',
          bit: null,
          unreadable:
              'it names instances by id, which only the tool that '
              'wrote the file can read; name them instead',
        );
      }
      instances = _names(parts.first, number);
      if (parts.length > 1) {
        final t = parts[1].value;
        if (t is! String) {
          throw NetOverlayFormatException(
            parts[1].line,
            'the terminal is ${_describe(t)}, expected a string',
          );
        }
        terminal = t;
      }
      if (parts.length > 2) bit = bitOf(parts[2]);
    }
  } else {
    final names = pathNode!.value;
    if (names is String) {
      return _textTarget(number, pathNode, kind);
    }
    instances = _names(pathNode, number);
    terminal = _string(item, 'terminal') ?? _string(item, 'term_id');
    bit = bitOf(item['bit']);
  }
  final segments = <String>[...instances, ?terminal];
  if (segments.isEmpty) {
    throw NetOverlayFormatException(
      line,
      'item $number names the top module itself, which is not drawn as a '
      '${kind == NetOverlayKind.cell ? 'cell' : 'pin'}',
    );
  }
  return (path: segments.join('.'), bit: bit, unreadable: null);
}

List<String> _names(_Node node, int number) {
  final value = node.value;
  if (value is List<_Node> && value.every((n) => n.value is String)) {
    return <String>[for (final n in value) n.value! as String];
  }
  throw NetOverlayFormatException(
    node.line,
    'the instance path of item $number is ${_describe(value)}, expected a '
    'list of instance names',
  );
}

final RegExp _bitSuffix = RegExp(r'\[(\d+)\]$');

/// A style-file target string: `u1/u2` (an instance), `u1/u2:A` or
/// `u1/u2:A[3]` (a pin), `y` or `d[1]` (a top-level port).
_Target _textTarget(int number, _Node node, NetOverlayKind kind) {
  final text = (node.value! as String).trim();
  if (text.isEmpty) {
    throw NetOverlayFormatException(node.line, 'item $number has no target');
  }
  if (kind == NetOverlayKind.cell) {
    return (
      path: text.split('/').where((s) => s.isNotEmpty).join('.'),
      bit: null,
      unreadable: null,
    );
  }
  final colon = text.lastIndexOf(':');
  final instance = colon < 0 ? '' : text.substring(0, colon);
  var terminal = colon < 0 ? text : text.substring(colon + 1);
  int? bit;
  final select = _bitSuffix.firstMatch(terminal);
  if (select != null) {
    bit = int.tryParse(select[1]!);
    if (bit == null) {
      throw NetOverlayFormatException(
        node.line,
        'item $number has a bit index too large to read',
      );
    }
    terminal = terminal.substring(0, select.start);
  }
  final segments = <String>[
    ...instance.split('/').where((s) => s.isNotEmpty),
    if (terminal.isNotEmpty) terminal,
  ];
  if (segments.isEmpty) {
    throw NetOverlayFormatException(node.line, 'item $number has no target');
  }
  return (path: segments.join('.'), bit: bit, unreadable: null);
}

String _describe(Object? value) => switch (value) {
  null => 'null',
  String() => '"$value"',
  bool() || num() => '$value',
  List<Object?>() => 'an array',
  Map<Object?, Object?>() => 'an object',
  _ => 'unreadable',
};

// ── JSON with lines ────────────────────────────────────────────────────

/// A JSON value and the line it starts on. Objects hold `Map<String,
/// _Node>`, arrays `List<_Node>`.
class _Node {
  const _Node(this.value, this.line);
  final Object? value;
  final int line;
}

/// A JSON reader (RFC 8259) that keeps the line of every value, so a
/// problem anywhere in the file names its line.
class _JsonReader {
  _JsonReader(this._text);

  final String _text;
  int _at = 0;
  int _line = 1;

  _Node document() {
    // A byte-order mark is not part of the JSON text.
    if (_text.startsWith('﻿')) _at = 1;
    _space();
    if (_at >= _text.length) _fail('the file is empty');
    final value = _value(0);
    _space();
    if (_at < _text.length) _fail('unexpected text after the JSON value');
    return value;
  }

  Never _fail(String message) =>
      throw NetOverlayFormatException(_line, 'not JSON: $message');

  void _space() {
    while (_at < _text.length) {
      final c = _text.codeUnitAt(_at);
      if (c == 0x0a) {
        _line++;
      } else if (c != 0x20 && c != 0x09 && c != 0x0d) {
        return;
      }
      _at++;
    }
  }

  _Node _value(int depth) {
    if (depth > 64) _fail('nested more than 64 levels deep');
    final line = _line;
    final c = _text[_at];
    switch (c) {
      case '{':
        _at++;
        final map = <String, _Node>{};
        _space();
        if (_peek('}')) {
          _at++;
          return _Node(map, line);
        }
        while (true) {
          _space();
          if (!_peek('"')) _fail('expected a quoted key');
          final key = _string();
          _space();
          if (!_peek(':')) _fail('expected ":" after "$key"');
          _at++;
          _space();
          if (_at >= _text.length) _fail('the file ends inside an object');
          map[key] = _value(depth + 1);
          _space();
          if (_peek(',')) {
            _at++;
            continue;
          }
          if (_peek('}')) {
            _at++;
            return _Node(map, line);
          }
          _fail('expected "," or "}"');
        }
      case '[':
        _at++;
        final list = <_Node>[];
        _space();
        if (_peek(']')) {
          _at++;
          return _Node(list, line);
        }
        while (true) {
          _space();
          if (_at >= _text.length) _fail('the file ends inside an array');
          list.add(_value(depth + 1));
          _space();
          if (_peek(',')) {
            _at++;
            continue;
          }
          if (_peek(']')) {
            _at++;
            return _Node(list, line);
          }
          _fail('expected "," or "]"');
        }
      case '"':
        return _Node(_string(), line);
      case 't':
        _word('true');
        return _Node(true, line);
      case 'f':
        _word('false');
        return _Node(false, line);
      case 'n':
        _word('null');
        return _Node(null, line);
      default:
        return _Node(_number(), line);
    }
  }

  bool _peek(String c) => _at < _text.length && _text[_at] == c;

  void _word(String word) {
    if (!_text.startsWith(word, _at)) _fail('unexpected "${_text[_at]}"');
    _at += word.length;
  }

  static final RegExp _numberPattern = RegExp(
    r'-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?',
  );

  num _number() {
    final match = _numberPattern.matchAsPrefix(_text, _at);
    if (match == null) _fail('unexpected "${_text[_at]}"');
    _at = match.end;
    final text = match[0]!;
    if (match[2] == null && match[3] == null) {
      return int.tryParse(text) ?? _fail('a number too large to read');
    }
    return double.parse(text);
  }

  static final RegExp _fourHex = RegExp(r'^[0-9a-fA-F]{4}$');

  String _string() {
    _at++; // the opening quote
    final out = StringBuffer();
    while (true) {
      if (_at >= _text.length) _fail('the file ends inside a string');
      final c = _text.codeUnitAt(_at);
      if (c == 0x22) {
        _at++;
        return out.toString();
      }
      if (c < 0x20) _fail('a control character inside a string');
      if (c != 0x5c) {
        out.writeCharCode(c);
        _at++;
        continue;
      }
      _at++;
      if (_at >= _text.length) _fail('the file ends inside a string');
      final e = _text[_at++];
      switch (e) {
        case '"':
        case r'\':
        case '/':
          out.write(e);
        case 'b':
          out.write('\b');
        case 'f':
          out.write('\f');
        case 'n':
          out.write('\n');
        case 'r':
          out.write('\r');
        case 't':
          out.write('\t');
        case 'u':
          if (_at + 4 > _text.length) _fail(r'a short \u escape');
          final digits = _text.substring(_at, _at + 4);
          // Exactly four hex digits: int.tryParse alone admits a sign
          // ("-001" reads as -1, which writeCharCode refuses).
          if (!_fourHex.hasMatch(digits)) {
            _fail(r'a \u escape that is not four hexadecimal digits');
          }
          out.writeCharCode(int.parse(digits, radix: 16));
          _at += 4;
        default:
          _fail('an unknown escape "\\$e"');
      }
    }
  }
}
