// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The cells a source line or range became. Every expected cell is read off
// the RTL listing in `source_range_design.dart` (or, for the native reader,
// the netlist text below), never from the lookup's own output.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/services/source_pane/source_range_lookup.dart';
import 'package:netcrux/services/verilog/native_netlist_reader.dart';
import 'package:path/path.dart' as p;

import '../../helpers/delete_quietly.dart';
import '../../helpers/source_range_design.dart';

typedef _Intersects = bool Function(SrcSpan span, int from, int to);

/// One oracle: lines [from] to [to] of [file] became exactly [cells]
/// (`module.cell`, in netlist order).
typedef _Oracle = ({
  String why,
  String file,
  int from,
  int to,
  List<String> cells,
});

const String _alu = kSourceRangeAluFile;

/// Read off the listing in `source_range_design.dart`.
const List<_Oracle> _oracles = <_Oracle>[
  (why: 'one line', file: _alu, from: 3, to: 3, cells: <String>['alu.add_sum']),
  (
    why: 'a multi-line statement from its first line',
    file: _alu,
    from: 4,
    to: 4,
    cells: <String>['alu.sub_diff'],
  ),
  (
    why: 'a multi-line statement from its last line',
    file: _alu,
    from: 5,
    to: 5,
    cells: <String>['alu.sub_diff'],
  ),
  (
    why: 'a range over three statements',
    file: _alu,
    from: 3,
    to: 6,
    cells: <String>['alu.add_sum', 'alu.sub_diff', 'alu.mux_pick'],
  ),
  (
    why: 'a range ending inside a multi-line statement',
    file: _alu,
    from: 2,
    to: 4,
    cells: <String>['alu.add_sum', 'alu.sub_diff'],
  ),
  (
    why: 'a range starting inside a multi-line always block',
    file: _alu,
    from: 9,
    to: 10,
    cells: <String>['alu.q_reg', 'alu.and_t'],
  ),
  (why: 'a blank line', file: _alu, from: 7, to: 7, cells: <String>[]),
  (
    why: 'a merged cell from its first statement',
    file: _alu,
    from: 10,
    to: 10,
    cells: <String>['alu.and_t'],
  ),
  (
    why: 'a merged cell from its second statement',
    file: _alu,
    from: 12,
    to: 12,
    cells: <String>['alu.and_t'],
  ),
  (
    why: 'the line between the merged statements',
    file: _alu,
    from: 11,
    to: 11,
    cells: <String>[],
  ),
  (
    why: 'a line with a cell the schematic does not draw',
    file: _alu,
    from: 13,
    to: 13,
    cells: <String>['alu.xor_t', 'alu.const_tie'],
  ),
  (
    why: 'the whole file, never the techmap cell',
    file: _alu,
    from: 1,
    to: 15,
    cells: <String>[
      'alu.add_sum',
      'alu.sub_diff',
      'alu.mux_pick',
      'alu.q_reg',
      'alu.and_t',
      'alu.xor_t',
      'alu.u_cnt',
      'alu.const_tie',
    ],
  ),
  (
    why: 'another file: its own cells only',
    file: kSourceRangeCounterFile,
    from: 3,
    to: 3,
    cells: <String>['counter.n_reg', 'counter.inc'],
  ),
  (
    why: 'past the end of the file',
    file: _alu,
    from: 40,
    to: 50,
    cells: <String>[],
  ),
];

/// The oracles [intersects] gets wrong, by their `why`.
List<String> _failures(NetlistModel model, _Intersects intersects) => <String>[
  for (final o in _oracles)
    if (!_sameList(
      cellsInSourceRange(
        model,
        o.file,
        o.from,
        o.to,
        intersects: intersects,
      ).cells.map((c) => c.toString()).toList(),
      o.cells,
    ))
      o.why,
];

bool _sameList(List<String> a, List<String> b) =>
    a.length == b.length &&
    <int>[for (var i = 0; i < a.length; i++) i].every((i) => a[i] == b[i]);

void main() {
  group('parseYosysSrcSpans', () {
    test('reads the end line of every form', () {
      expect(parseYosysSrcSpans('t.v:3.5-4.12'), const <SrcSpan>[
        SrcSpan(file: 't.v', startLine: 3, endLine: 4),
      ]);
      // After a column, an end without a dot is the end column.
      expect(parseYosysSrcSpans('t.v:3.5-20'), const <SrcSpan>[
        SrcSpan(file: 't.v', startLine: 3, endLine: 3),
      ]);
      expect(parseYosysSrcSpans('t.v:3-5'), const <SrcSpan>[
        SrcSpan(file: 't.v', startLine: 3, endLine: 5),
      ]);
      expect(parseYosysSrcSpans('t.v:3'), const <SrcSpan>[
        SrcSpan(file: 't.v', startLine: 3, endLine: 3),
      ]);
      expect(parseYosysSrcSpans('t.v:3.7'), const <SrcSpan>[
        SrcSpan(file: 't.v', startLine: 3, endLine: 3),
      ]);
    });

    test('keeps every |-joined span, in order', () {
      expect(
        parseYosysSrcSpans('/w/a.v:10.13-10.24|/w/b.v:2.1-4.2'),
        const <SrcSpan>[
          SrcSpan(file: '/w/a.v', startLine: 10, endLine: 10),
          SrcSpan(file: '/w/b.v', startLine: 2, endLine: 4),
        ],
      );
    });

    test('skips tool sources and entries that do not parse', () {
      expect(
        parseYosysSrcSpans(
          'proc_dff.cc:220|/usr/share/yosys/techmap.v:1.1-200.10|'
          'junk|t.v:0|t.v:4.1-4.9',
        ),
        const <SrcSpan>[SrcSpan(file: 't.v', startLine: 4, endLine: 4)],
      );
      expect(parseYosysSrcSpans(null), isEmpty);
      expect(parseYosysSrcSpans(''), isEmpty);
    });

    test('an end before its start is the start line', () {
      expect(parseYosysSrcSpans('t.v:9.1-7.3'), const <SrcSpan>[
        SrcSpan(file: 't.v', startLine: 9, endLine: 9),
      ]);
    });
  });

  group('cellsInSourceRange', () {
    final model = sourceRangeDesign();

    for (final o in _oracles) {
      test('${o.why}: lines ${o.from}-${o.to}', () {
        final match = cellsInSourceRange(model, o.file, o.from, o.to);
        expect(match.ambiguousFile, isFalse);
        expect(match.cells.map((c) => c.toString()).toList(), o.cells);
      });
    }

    test('a backwards range is the same range', () {
      expect(
        cellsInSourceRange(model, _alu, 6, 3).cells.map((c) => c.toString()),
        <String>['alu.add_sum', 'alu.sub_diff', 'alu.mux_pick'],
      );
    });

    test('the file as an absolute path, as the pane passes it', () {
      expect(
        cellsInSourceRange(
          model,
          '/work/$_alu',
          5,
          5,
        ).cells.map((c) => c.toString()),
        <String>['alu.sub_diff'],
      );
    });

    test('a file that is not a source of the design maps nothing', () {
      for (final file in <String>[
        'rtl/other.v',
        '/elsewhere/rtl/alu.v',
        'techmap.v',
        'lu.v',
      ]) {
        final match = cellsInSourceRange(model, file, 1, 200);
        expect(match.cells, isEmpty, reason: file);
        expect(match.ambiguousFile, isFalse, reason: file);
      }
    });

    test('each cell names itself as the source pane does', () {
      final cell = cellsInSourceRange(model, _alu, 3, 3).cells.single;
      expect(cell.elementId.path, 'alu.add_sum:cell');
    });

    test('a basename that matches two files is ambiguous, never a guess', () {
      final twin = sourceRangeDesign(srcRoot: '/w/a');
      final other = sourceRangeDesign(srcRoot: '/w/b');
      final both = NetlistModel(
        creator: 'hand-written',
        modules: {
          'alu': twin.modules['alu']!,
          'counter': other.modules['counter']!.copyWith(
            cells: {
              'n_reg': other.modules['counter']!.cells['n_reg']!.copyWith(
                attributes: const <String, String>{
                  'src': '/w/b/rtl/alu.v:3.3-3.36',
                },
              ),
            },
          ),
        },
      );
      final ambiguous = cellsInSourceRange(both, _alu, 3, 3);
      expect(ambiguous.ambiguousFile, isTrue);
      expect(ambiguous.cells, isEmpty);
      // A longer path, or the exact one, says which.
      expect(
        cellsInSourceRange(both, 'a/$_alu', 3, 3).cells.map((c) => '$c'),
        <String>['alu.add_sum'],
      );
      expect(
        cellsInSourceRange(both, '/w/b/$_alu', 3, 3).cells.map((c) => '$c'),
        <String>['counter.n_reg'],
      );
    });

    // Rule 8: a deliberately broken intersect must fail the oracles above.
    group('mutation proof of the intersect test', () {
      test('the real test passes every oracle', () {
        expect(
          _failures(model, (s, from, to) => s.intersects(from, to)),
          isEmpty,
        );
      });

      test('matching on the span start line alone fails', () {
        final failed = _failures(
          model,
          (s, from, to) => s.startLine >= from && s.startLine <= to,
        );
        expect(failed, contains('a multi-line statement from its last line'));
        expect(
          failed,
          contains('a range starting inside a multi-line always block'),
        );
      });

      test('matching on the span end line alone fails', () {
        expect(
          _failures(
            model,
            (s, from, to) => s.endLine >= from && s.endLine <= to,
          ),
          contains('a multi-line statement from its first line'),
        );
      });

      test('a strict comparison fails', () {
        expect(
          _failures(
            model,
            (s, from, to) => s.startLine < to && s.endLine > from,
          ),
          contains('one line'),
        );
      });
    });
  });

  group('sourceFileMatches', () {
    test('compares whole trailing segments, either way round', () {
      expect(sourceFileMatches('rtl/alu.v', '/work/rtl/alu.v'), isTrue);
      expect(sourceFileMatches('/work/rtl/alu.v', 'rtl/alu.v'), isTrue);
      expect(sourceFileMatches(r'rtl\alu.v', '/work/rtl/alu.v'), isTrue);
      expect(sourceFileMatches('./rtl/alu.v', '/work/rtl/alu.v'), isTrue);
      expect(sourceFileMatches('alu.v', 'rtl/xalu.v'), isFalse);
      expect(sourceFileMatches('core/alu.v', '/work/rtl/alu.v'), isFalse);
    });

    test('two absolute paths match only when equal', () {
      expect(sourceFileMatches('/work/rtl/alu.v', '/work/rtl/alu.v'), isTrue);
      expect(sourceFileMatches('/work/rtl/alu.v', '/other/rtl/alu.v'), isFalse);
      expect(sourceFileMatches('/rtl/alu.v', '/work/rtl/alu.v'), isFalse);
    });
  });

  group('SourceLineRange.parse', () {
    test('reads the convention', () {
      final one = SourceLineRange.parse('rtl/alu.v:3')!;
      expect((one.file, one.startLine, one.endLine), ('rtl/alu.v', 3, 3));
      final range = SourceLineRange.parse('rtl/alu.v:3-6')!;
      expect((range.startLine, range.endLine), (3, 6));
      expect(range.isAbsolute, isFalse);
      // A column after one line is that line, never part of the file name.
      final column = SourceLineRange.parse('rtl/alu.v:3:5')!;
      expect(
        (column.file, column.startLine, column.endLine),
        (
          'rtl/alu.v',
          3,
          3,
        ),
      );
      expect(SourceLineRange.parse('/work/rtl/alu.v:3-4')!.isAbsolute, isTrue);
      final windows = SourceLineRange.parse(r'C:\work\alu.v:3')!;
      expect(windows.file, 'C:/work/alu.v');
      expect(windows.isAbsolute, isTrue);
    });

    test('refuses anything that is not plainly a source line', () {
      for (final path in <String>[
        '',
        'rtl/alu.v',
        'rtl/alu.v:0',
        'rtl/alu.v:6-3',
        ':3',
        '../x/alu.v:3',
        'rtl/../alu.v:3',
        'file:///work/rtl/alu.v#L3',
        r'\src\alu.v:3',
        'rtl/a\u0000.v:3',
        'rtl/:3',
      ]) {
        expect(SourceLineRange.parse(path), isNull, reason: path);
      }
    });
  });

  group('the native gate-level reader', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('nc_src_range'));
    tearDown(() => deleteQuietly(dir));

    test('its line numbers map lines to gates the same way', () {
      final file = File(p.join(dir.path, 'n.v'))
        ..writeAsStringSync('''
module t (input a, input b, output y);
  wire w;
  AND2 u1 (.A(a), .B(b),
           .Y(w));
  INV u2 (.A(w), .Y(y));
endmodule
''');
      final outcome = readGateLevelNetlist(
        NativeReadRequest(sourceFiles: <String>[file.path], topModule: 't'),
      );
      expect(outcome, isA<NativeReadSuccess>());
      final model = (outcome! as NativeReadSuccess).model;
      List<String> at(int from, int to) => cellsInSourceRange(
        model,
        'n.v',
        from,
        to,
      ).cells.map((c) => c.toString()).toList();
      // u1 is written over lines 3 and 4, u2 on line 5.
      expect(at(4, 4), <String>['t.u1']);
      expect(at(5, 5), <String>['t.u2']);
      expect(at(2, 2), isEmpty);
      expect(at(1, 6), <String>['t.u1', 't.u2']);
    });
  });
}
