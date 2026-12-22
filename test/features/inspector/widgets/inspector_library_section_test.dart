// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Inspector's cell-library data sheet: a selected standard cell shows its
// function, storage, area, pins, power and ground pins, the library file the
// design uses and every library that defines it; a selected instance of a
// module of the design shows the area of the cells inside it.

import 'package:crux_material/crux_material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/inspector/widgets/inspector_panel.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/liberty_cell_providers.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/liberty/liberty_cell_index.dart';
import 'package:netcrux/services/liberty/liberty_library.dart';
import 'package:netcrux/services/liberty/liberty_parser.dart';
import 'package:netcrux/services/liberty/module_area_rollup.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';

String _cells(String corner) =>
    '''
library ($corner) {
  cell (NAND2) {
    area : 3.75 ;
    pg_pin (VPWR) { pg_type : primary_power ; }
    pg_pin (VGND) { pg_type : primary_ground ; }
    pg_pin (VSUB) { }
    pin (A) { direction : input ; }
    pin (B) { direction : input ; }
    pin (Y) { direction : output ; function : "!(A&B)" ; }
  }
  cell (DFFR) {
    area : 20 ;
    ff (IQ, IQN) { clocked_on : "CLK" ; next_state : "D" ; clear : "!RST_B" ; }
    pin (CLK) { direction : input ; clock : true ; }
    pin (D) { direction : input ; }
    pin (RST_B) { direction : input ; }
    pin (Q) { direction : output ; function : "IQ" ; }
  }
  cell (INV) {
    area : 1.5 ;
    pin (A) { direction : input ; }
    pin (Y) { direction : output ; function : "!A" ; }
  }
}
''';

final LibertyCellIndex _index = LibertyCellIndex(<LibertyLibrary>[
  LibertyParser.parseString(_cells('cells_tt'), path: '/pdk/lib/tt.lib'),
  LibertyParser.parseString(_cells('cells_ss'), path: '/pdk/lib/ss.lib'),
]);

Map<String, Object?> _cell(String type) => <String, Object?>{
  'type': type,
  'connections': <String, Object?>{},
};

final NetlistModel _model = NetlistModel.fromJson(<String, Object?>{
  'creator': 'test',
  'modules': <String, Object?>{
    'top': <String, Object?>{
      'attributes': const <String, Object?>{'top': '1'},
      'cells': <String, Object?>{
        'u_nand': _cell('NAND2'),
        'u_ff': _cell('DFFR'),
        'u_sub': _cell('sub'),
        'u_and': _cell(r'$and'),
      },
    },
    'sub': <String, Object?>{
      'attributes': const <String, Object?>{},
      'cells': <String, Object?>{
        'i0': _cell('INV'),
        'i1': _cell('INV'),
        'x': _cell(r'$xor'),
      },
    },
    for (final name in <String>['NAND2', 'DFFR', 'INV'])
      name: <String, Object?>{
        'attributes': <String, Object?>{'blackbox': '1'},
      },
  },
});

ProviderContainer _container([LibertyCellIndex? index]) {
  final cells = index ?? _index;
  final root = HierarchyNode.rootOf(_model)!;
  final symbols = cells.symbolsFor(_model);
  final container = ProviderContainer(
    overrides: <Override>[
      currentLaidOutGraphProvider.overrideWith(
        (ref) async => LaidOutGraph(
          graph: SchematicGraphBuilder(liberty: symbols).build(_model, root),
          layout: const NetlistLayout(
            nodes: <NodePosition>[],
            edges: <EdgeRoute>[],
            bounds: BoundingBox(x: 0, y: 0, width: 0, height: 0),
          ),
        ),
      ),
      libertyCellIndexProvider.overrideWith((ref) async => cells),
      libertyCellSymbolsProvider.overrideWith((ref) async => symbols),
      moduleAreaRollupProvider.overrideWith(
        (ref) => ModuleAreaRollup(_model, cells),
      ),
    ],
  );
  container.read(hierarchyTreeProvider.notifier).setModel(_model);
  return container;
}

Future<void> _show(
  WidgetTester tester,
  String cellId, {
  Locale locale = const Locale('en'),
  LibertyCellIndex? index,
  double width = 420,
}) async {
  final container = _container(index);
  addTearDown(container.dispose);
  container
      .read(selectedElementProvider.notifier)
      .select(SelectedElement.cell(cellId: cellId));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10N.localizationsDelegates,
        supportedLocales: L10N.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 1200,
              child: const InspectorPanel(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The Text whose characters, zero-width spaces aside, are [text].
Finder _shownAs(String text) => find.byWidgetPredicate(
  (w) => w is Text && w.data?.replaceAll(kZeroWidthSpace, '') == text,
);

/// Each line [finder]'s paragraph laid out, as the characters it holds.
List<String> _lines(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  );
  // The same text, laid out to the same width.
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
    strutStyle: paragraph.strutStyle,
    textWidthBasis: paragraph.textWidthBasis,
  )..layout(maxWidth: paragraph.constraints.maxWidth);
  addTearDown(painter.dispose);
  final text = paragraph.text.toPlainText();
  final lines = <String>[];
  var offset = 0;
  while (offset < text.length) {
    final line = painter.getLineBoundary(TextPosition(offset: offset));
    if (line.end <= offset) break;
    lines.add(text.substring(line.start, line.end));
    offset = line.end;
  }
  return lines;
}

void main() {
  testWidgets('a gate shows its function, area, pins and libraries', (
    tester,
  ) async {
    await _show(tester, 'u_nand');
    expect(find.text('Cell library'), findsOneWidget);
    expect(find.text('nandGate'), findsOneWidget);
    expect(find.text('Y = !(A&B)'), findsOneWidget);
    expect(find.text('3.75'), findsOneWidget);
    // The Library file row names the file; its full path is the hover text.
    expect(find.text('/pdk/lib/tt.lib'), findsNothing);
    expect(_shownAs('tt.lib'), findsOneWidget);
    expect(find.text('Defined in'), findsOneWidget);
    expect(find.text('cells_tt (tt.lib)'), findsOneWidget);
    expect(find.text('cells_ss (ss.lib)'), findsOneWidget);
    expect(find.text('Library pins'), findsOneWidget);
    expect(find.text('Power and ground pins'), findsOneWidget);
    expect(find.text('primary_power'), findsOneWidget);
    expect(find.text('primary_ground'), findsOneWidget);
    expect(find.text('no pg_type'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a flip-flop shows its storage, its clear and its clock pin', (
    tester,
  ) async {
    await _show(tester, 'u_ff');
    expect(
      find.text('Flip-flop, next state D, clocked on CLK'),
      findsOneWidget,
    );
    expect(find.text('!RST_B'), findsOneWidget);
    expect(find.text('input, clock'), findsOneWidget);
    expect(find.text('Q = IQ'), findsOneWidget);
    // No supply pins, no section for them.
    expect(find.text('Power and ground pins'), findsNothing);
  });

  testWidgets('an instance of a module shows the area summed inside it, '
      'partial when a cell has none', (tester) async {
    await _show(tester, 'u_sub');
    // Two INV of 1.5; the $xor has no area.
    expect(find.text('Area'), findsOneWidget);
    expect(find.text('3 (partial)'), findsOneWidget);
    expect(find.text('Cell library'), findsNothing);
  });

  testWidgets('a cell no library defines has no data sheet', (tester) async {
    await _show(tester, 'u_and');
    expect(find.text('Cell library'), findsNothing);
    expect(find.text('Area'), findsNothing);
  });

  group('the Library file row in a narrow Inspector', () {
    const path = '/very/long/dir/sky130_fd_sc_hd__tt_025C_1v80.lib.gz';
    const name = 'sky130_fd_sc_hd__tt_025C_1v80.lib.gz';
    final longPath = LibertyCellIndex(<LibertyLibrary>[
      LibertyParser.parseString(_cells('cells_tt'), path: path),
    ]);
    // Narrow enough that the long file name wraps.
    const narrow = 280.0;

    testWidgets('shows the file name, never the directories', (tester) async {
      await _show(tester, 'u_nand', index: longPath, width: narrow);
      expect(_shownAs(name), findsOneWidget);
      expect(find.textContaining('/very/long/dir'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('has the full path as its hover text', (tester) async {
      await _show(tester, 'u_nand', index: longPath, width: narrow);
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: _shownAs(name), matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, path);
      expect(tooltip.excludeFromSemantics, isTrue);
    });

    testWidgets('gives a screen reader the full path', (tester) async {
      final semantics = tester.ensureSemantics();
      await _show(tester, 'u_nand', index: longPath, width: narrow);
      final node = tester.getSemantics(find.bySemanticsLabel('Library file'));
      expect(node.label, 'Library file');
      expect(node.value, path);
      semantics.dispose();
    });

    testWidgets('wraps only after a separator, never mid-word', (tester) async {
      await _show(tester, 'u_nand', index: longPath, width: narrow);
      final lines = _lines(tester, _shownAs(name));
      expect(lines.length, greaterThan(1), reason: 'too wide for one line');
      expect(lines.join().replaceAll(kZeroWidthSpace, ''), name);
      for (final line in lines.take(lines.length - 1)) {
        expect(
          line,
          anyOf(endsWith(kZeroWidthSpace), endsWith('_'), endsWith('.')),
          reason: 'a line ends inside a word: "$line"',
        );
      }
    });
  });

  test('a file name may break only after a run of separators', () {
    // Hand-derived: a zero-width space (U+200B, written out by code point)
    // after each run of . _ - that has more of the name after it, none at the
    // end.
    final zw = String.fromCharCode(0x200B);
    expect(kZeroWidthSpace, zw);
    expect(
      fileNameBreakable('sky130_fd_sc_hd__tt.lib.gz'),
      'sky130_${zw}fd_${zw}sc_${zw}hd__${zw}tt.${zw}lib.${zw}gz',
    );
    expect(fileNameBreakable('a-b'), 'a-${zw}b');
    expect(fileNameBreakable('lib_'), 'lib_');
    expect(fileNameBreakable('plain'), 'plain');
  });

  for (final locale in L10N.supportedLocales) {
    testWidgets('pumps cleanly in ${locale.toLanguageTag()}', (tester) async {
      await _show(tester, 'u_ff', locale: locale);
      expect(tester.takeException(), isNull);
      await _show(tester, 'u_sub', locale: locale);
      expect(tester.takeException(), isNull);
    });
  }

  group('the header at the narrowest Inspector', () {
    // NetCrux lets the Inspector shrink to 200 px (`rightMinSize` in the IDE
    // layout). Open-core build: Go to source, a 4 px gap and the Pro badge.
    const narrowest = 200.0;
    // TextButton.icon builds a private subclass, so match by type test.
    Finder buttonLabelled(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is TextButton),
    );
    Finder goToSource() => buttonLabelled('Go to source');

    for (final locale in L10N.supportedLocales) {
      testWidgets('fits in ${locale.toLanguageTag()}', (tester) async {
        await _show(tester, 'u_nand', locale: locale, width: narrowest);
        expect(tester.takeException(), isNull);
        final l10n = await L10N.delegate.load(locale);
        final button = buttonLabelled(l10n.inspectorGoToSource);
        expect(button, findsOneWidget);
        expect(tester.getTopRight(button).dx, lessThanOrEqualTo(narrowest));
        // The heading keeps its half of the header.
        expect(
          tester
              .getSize(
                find.text(
                  inspectorHeading(
                    l10n,
                    const SelectedElement.cell(cellId: 'u_nand'),
                  ),
                ),
              )
              .width,
          greaterThan(60),
        );
      });
    }

    testWidgets('Go to source keeps its whole name for a screen reader and '
        'the pointer', (tester) async {
      final semantics = tester.ensureSemantics();
      await _show(tester, 'u_nand', width: narrowest);
      final label = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text('Go to source'),
          matching: find.byType(RichText),
        ),
      );
      expect(label.didExceedMaxLines, isTrue, reason: 'ellipsized at 200 px');
      expect(find.bySemanticsLabel('Go to source'), findsOneWidget);
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(
          of: find.text('Go to source'),
          matching: find.byType(Tooltip),
        ),
      );
      expect(tooltip.message, 'Go to source');
      expect(tooltip.excludeFromSemantics, isTrue);
      semantics.dispose();
    });

    testWidgets('Go to source is a Tab stop', (tester) async {
      await _show(tester, 'u_nand', width: narrowest);
      var reached = false;
      for (var i = 0; i < 8 && !reached; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        reached =
            focused != null &&
            find
                .ancestor(
                  of: find.byWidget(focused.widget),
                  matching: goToSource(),
                )
                .evaluate()
                .isNotEmpty;
      }
      expect(reached, isTrue);
    });
  });
}
