// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_cxp/crux_cxp.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/services/host_bridge/element_source_location.dart'
    show isToolSourcePath;

/// One span of a Yosys `src` attribute: the lines of [file] it covers,
/// 1-based and inclusive.
@immutable
class SrcSpan {
  /// Creates a span.
  const SrcSpan({
    required this.file,
    required this.startLine,
    required this.endLine,
  });

  /// The file as the attribute names it.
  final String file;

  /// The first line the span covers.
  final int startLine;

  /// The last line the span covers; never before [startLine].
  final int endLine;

  /// Whether the span covers any line from [from] to [to], inclusive.
  bool intersects(int from, int to) => startLine <= to && endLine >= from;

  @override
  bool operator ==(Object other) =>
      other is SrcSpan &&
      other.file == file &&
      other.startLine == startLine &&
      other.endLine == endLine;

  @override
  int get hashCode => Object.hash(file, startLine, endLine);

  @override
  String toString() => 'SrcSpan($file:$startLine-$endLine)';
}

/// The spans a Yosys `src` attribute names, each with the lines it covers.
///
/// Each `|`-separated entry is `file:line[.col][-line[.col]]`:
///
/// - `t.v:3.5-4.12` covers lines 3 to 4;
/// - `t.v:3.5-20` covers line 3 only: after a column, an end without a dot is
///   the end column on the same line (the one-line form Yosys documents);
/// - `t.v:3-5` covers lines 3 to 5;
/// - `t.v:3` and `t.v:3.5` cover line 3.
///
/// An end before its start is read as the start line. A span in a tool's own
/// sources ([isToolSourcePath]) is skipped, as Go to Source skips it, and so
/// is an entry that does not parse.
List<SrcSpan> parseYosysSrcSpans(String? src) {
  if (src == null || src.isEmpty) return const <SrcSpan>[];
  final out = <SrcSpan>[];
  for (final part in src.split('|')) {
    final match = _srcSpan.firstMatch(part.trim());
    if (match == null) continue;
    final file = match.group(1)!;
    if (isToolSourcePath(file)) continue;
    final start = int.tryParse(match.group(2)!);
    if (start == null || start < 1) continue;
    final hasStartColumn = match.group(3) != null;
    final endFirst = match.group(4);
    final hasEndColumn = match.group(5) != null;
    var end = start;
    if (endFirst != null && (hasEndColumn || !hasStartColumn)) {
      end = int.tryParse(endFirst) ?? start;
    }
    if (end < start) end = start;
    out.add(SrcSpan(file: file, startLine: start, endLine: end));
  }
  return out;
}

/// `file`, `line`, optional `.col`, optional `-a` or `-a.b`.
final RegExp _srcSpan = RegExp(r'^(.+):(\d+)(\.\d+)?(?:-(\d+)(\.\d+)?)?$');

/// A cell of the netlist, by the module that declares it.
@immutable
class SourceRangeCell {
  /// Creates a reference.
  const SourceRangeCell({required this.module, required this.cell});

  /// The name of the module the cell is declared in.
  final String module;

  /// The cell's name in [module], exactly as the netlist keys it.
  final String cell;

  /// The cell as the source pane names elements: `<module>.<cell>:cell`.
  ElementId get elementId =>
      ElementId(kind: ElementKind.instance, path: '$module.$cell:cell');

  @override
  bool operator ==(Object other) =>
      other is SourceRangeCell && other.module == module && other.cell == cell;

  @override
  int get hashCode => Object.hash(module, cell);

  @override
  String toString() => '$module.$cell';
}

/// What [cellsInSourceRange] found.
@immutable
class SourceRangeMatch {
  /// Creates a result.
  const SourceRangeMatch({required this.cells, this.ambiguousFile = false});

  /// No cell, and the file was not ambiguous.
  static const SourceRangeMatch none = SourceRangeMatch(
    cells: <SourceRangeCell>[],
  );

  /// The cells whose `src` covers a line of the range, in module order and
  /// then the netlist's cell order.
  final List<SourceRangeCell> cells;

  /// Whether the requested file named more than one source file of the
  /// design, so nothing was looked up. Always with no [cells].
  final bool ambiguousFile;
}

/// The cells of [model] that come from lines [startLine] to [endLine] of
/// [file]: those with a `src` span in that file that covers any of the
/// lines ([SrcSpan.intersects]). A multi-line statement is found from any of
/// its lines, and a cell merged from several statements (`|`-joined spans)
/// from any of them.
///
/// [file] is matched against the files the `src` attributes name. An exact
/// match wins. Otherwise the two are compared by whole trailing path
/// segments, either way round ([sourceFileMatches]); when that leaves more
/// than one distinct file, nothing is looked up and the result says
/// [SourceRangeMatch.ambiguousFile], rather than guess between `a/alu.v` and
/// `b/alu.v`.
///
/// [intersects] is the test applied to each span; the default is
/// [SrcSpan.intersects]. Tests pass a broken one to prove the oracle tests
/// catch it.
SourceRangeMatch cellsInSourceRange(
  NetlistModel model,
  String file,
  int startLine,
  int endLine, {
  bool Function(SrcSpan span, int from, int to) intersects = _intersects,
}) {
  final from = startLine <= endLine ? startLine : endLine;
  final to = startLine <= endLine ? endLine : startLine;
  if (file.isEmpty || to < 1) return SourceRangeMatch.none;

  // Every cell's spans, parsed once.
  final spans = <(String, String, List<SrcSpan>)>[];
  final files = <String>{};
  for (final module in model.modules.values) {
    for (final entry in module.cells.entries) {
      final parsed = parseYosysSrcSpans(entry.value.attributes['src']);
      if (parsed.isEmpty) continue;
      spans.add((module.name, entry.key, parsed));
      for (final span in parsed) {
        files.add(span.file);
      }
    }
  }

  final String chosen;
  if (files.contains(file)) {
    chosen = file;
  } else {
    final matching = <String>[
      for (final candidate in files)
        if (sourceFileMatches(file, candidate)) candidate,
    ];
    if (matching.isEmpty) return SourceRangeMatch.none;
    if (matching.length > 1) {
      return const SourceRangeMatch(
        cells: <SourceRangeCell>[],
        ambiguousFile: true,
      );
    }
    chosen = matching.single;
  }

  final cells = <SourceRangeCell>[];
  for (final (module, cell, parsed) in spans) {
    for (final span in parsed) {
      if (span.file == chosen && intersects(span, from, to)) {
        cells.add(SourceRangeCell(module: module, cell: cell));
        break;
      }
    }
  }
  return SourceRangeMatch(cells: cells);
}

bool _intersects(SrcSpan span, int from, int to) => span.intersects(from, to);

/// Whether [requested] and [srcFile] name the same file when compared by
/// whole trailing path segments, either way round: `rtl/alu.v` matches
/// `/work/rtl/alu.v`, and `/work/rtl/alu.v` matches a `src` of `rtl/alu.v`
/// written by a Yosys run from `/work`. Two absolute paths match only when
/// equal (their leading empty segment has to line up). `/` and `\` both
/// separate; `.` segments are ignored; never `rtl/xalu.v` against `alu.v`.
bool sourceFileMatches(String requested, String srcFile) {
  final a = _segments(requested);
  final b = _segments(srcFile);
  if (a.isEmpty || b.isEmpty) return false;
  final shorter = a.length <= b.length ? a : b;
  final longer = identical(shorter, a) ? b : a;
  final offset = longer.length - shorter.length;
  for (var i = 0; i < shorter.length; i++) {
    if (shorter[i] != longer[offset + i]) return false;
  }
  return true;
}

List<String> _segments(String path) {
  final parts = path.replaceAll(r'\', '/').split('/');
  return <String>[
    for (final (i, part) in parts.indexed)
      // Keep a leading empty segment: it marks an absolute path.
      if (part != '.' && (part.isNotEmpty || i == 0)) part,
  ];
}

/// A source line or range a peer named in a CXP `source` element: the
/// convention `<file>:<line>[-<line>]` (CXP §8.2 since 1.3 rev. 14), with
/// `<file>:<line>:<col>` read as that line.
@immutable
class SourceLineRange {
  /// Creates a range.
  const SourceLineRange({
    required this.file,
    required this.startLine,
    required this.endLine,
  });

  /// The file, with `/` separators: relative to the project root, or
  /// absolute.
  final String file;

  /// The first line, 1-based.
  final int startLine;

  /// The last line, inclusive; never before [startLine].
  final int endLine;

  /// Whether [file] is absolute (a `/` root or a drive letter).
  bool get isAbsolute => file.startsWith('/') || _drive.hasMatch(file);

  /// Parses a `source` element's path, or returns null when it is not the
  /// convention: a `file://` URI, a path with no line, a line below 1, a NUL,
  /// a `..` segment, a rooted path with no drive (`\src\a.v`, which names no
  /// file), or a range that runs backwards. A peer chose the string, so
  /// anything that is not plainly a source line is refused.
  static SourceLineRange? parse(String path) {
    if (path.isEmpty || path.contains('\u0000')) return null;
    if (path.startsWith('file:')) return null;
    final match = _convention.firstMatch(path);
    if (match == null) return null;
    final raw = match.group(1)!;
    final start = int.tryParse(match.group(2)!);
    final endText = match.group(3);
    final end = endText == null ? start : int.tryParse(endText);
    if (start == null || end == null || start < 1 || end < start) return null;
    if (raw.startsWith(r'\') && !raw.startsWith(r'\\')) return null;
    final file = raw.replaceAll(r'\', '/');
    if (file.isEmpty) return null;
    final segments = file.split('/');
    if (segments.any((s) => s == '..')) return null;
    if (segments.last.isEmpty) return null;
    return SourceLineRange(file: file, startLine: start, endLine: end);
  }

  /// `file`, `line`, then `-line` or a `:col` to ignore.
  static final RegExp _convention = RegExp(
    r'^(.+?):(\d+)(?:-(\d+)|:\d+)?$',
  );

  static final RegExp _drive = RegExp('^[A-Za-z]:/');
}
