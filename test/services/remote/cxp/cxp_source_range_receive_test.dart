// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// What NetCrux does with a `source` element naming a line or a range
// (`<file>:<line>[-<line>]`, CXP §8.2 since 1.3 rev. 14): the cells those
// lines became are selected and framed, in the scope they are in. Expected
// cells are read off the RTL listing in `source_range_design.dart`.

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:crux_telemetry/crux_telemetry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/selection/selection.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/hierarchy/providers/scope_flash_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/features/viewer/providers/reveal_request_notifier.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/features/viewer/services/show_source_cells.dart';
import 'package:netcrux/services/remote/cxp/cxp_inbound_handler.dart';
import 'package:netcrux/services/source_pane/source_range_lookup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/cxp_test_overrides.dart';
import '../../../helpers/formal_flow_design.dart' show laidOutScope;
import '../../../helpers/source_range_design.dart';

class _RecordingTelemetry implements TelemetryService {
  final List<TelemetryEvent> events = <TelemetryEvent>[];

  @override
  void record(TelemetryEvent event) => events.add(event);
}

const PeerIdentity _vscode = PeerIdentity(
  peerId: 'vscode-test',
  productName: 'vscode',
  productVersion: '2.1.0-test',
);

ProviderContainer _tab(ProviderContainer root, NetlistModel? model) {
  final tab = ProviderContainer(
    parent: root,
    overrides: <Override>[
      currentProjectProvider.overrideWith(CurrentProject.new),
      hierarchyTreeProvider.overrideWith(HierarchyTreeNotifier.new),
      selectedElementProvider.overrideWith(SelectedElementNotifier.new),
      traceOverlayProvider.overrideWith(TraceOverlayNotifier.new),
      revealRequestProvider.overrideWith(RevealRequestNotifier.new),
      scopeFlashProvider.overrideWith(ScopeFlashNotifier.new),
      currentLaidOutGraphProvider.overrideWith((ref) async {
        final scope = ref.watch(hierarchyTreeProvider).selected;
        return scope == null || model == null
            ? LaidOutGraph.empty
            : laidOutScope(model, scope);
      }),
    ],
  );
  if (model != null) tab.read(hierarchyTreeProvider.notifier).setModel(model);
  return tab;
}

class _Rig {
  _Rig({NetlistModel? model, bool loaded = true}) {
    root = ProviderContainer(
      overrides: <Override>[
        ...netcruxCxpOffTestOverrides(),
        telemetryServiceProvider.overrideWithValue(telemetry),
        cruxCxpAttentionRequesterProvider.overrideWithValue(() {}),
      ],
    );
    tab = _tab(root, loaded ? (model ?? sourceRangeDesign()) : null);
    handler = NetcruxCxpRequestHandler(
      rootContainer: root,
      activeTabContainerLookup: () => tab,
      selectionFramer: (_) {
        frames++;
        return true;
      },
      elementFramer: (_, _) => true,
    );
  }

  final _RecordingTelemetry telemetry = _RecordingTelemetry();
  late final ProviderContainer root;
  late final ProviderContainer tab;
  late final NetcruxCxpRequestHandler handler;
  int frames = 0;

  Future<void> dispose() async {
    await handler.dispose();
    tab.dispose();
    root.dispose();
  }

  Future<CruxCxpHandlerResult> highlight(String path) => handler.highlight(
    RequestHighlight(
      element: ElementId(kind: ElementKind.source, path: path),
    ),
    _vscode,
  );

  Set<SelectedElement> get selected =>
      tab.read(selectedElementProvider).elements;

  List<bool> get crossProbes => <bool>[
    for (final e in telemetry.events)
      if (e.name == 'cxp.crossprobe') e.properties['honored']! as bool,
  ];
}

Set<SelectedElement> _cells(List<String> names) => <SelectedElement>{
  for (final n in names) SelectedElement.cell(cellId: n),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a range selects and frames the cells those lines became', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    final ack = await rig.highlight('$kSourceRangeAluFile:3-6');
    expect(ack.honored, isTrue, reason: ack.reason);
    expect(ack.reason, isNull);
    expect(rig.selected, _cells(<String>['add_sum', 'sub_diff', 'mux_pick']));
    expect(
      rig.tab.read(selectedElementProvider).primary,
      const SelectedElement.cell(cellId: 'add_sum'),
    );
    expect(rig.frames, 1);
    expect(rig.crossProbes, <bool>[true]);
  });

  test('one line of a multi-line statement selects its cell', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    final ack = await rig.highlight('$kSourceRangeAluFile:5');
    expect(ack.honored, isTrue, reason: ack.reason);
    expect(rig.selected, _cells(<String>['sub_diff']));
  });

  test('a column is read as its line; an undrawn cell is left out', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    final ack = await rig.highlight('$kSourceRangeAluFile:13:7');
    expect(ack.honored, isTrue, reason: ack.reason);
    // Line 13 also carries const_tie, which the schematic does not draw.
    expect(rig.selected, _cells(<String>['xor_t']));
  });

  test('a line of another module shows the scope it is in', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    final ack = await rig.highlight('$kSourceRangeCounterFile:3');
    expect(ack.honored, isTrue, reason: ack.reason);
    expect(rig.tab.read(hierarchyTreeProvider).selected!.path, <String>[
      'u_cnt',
    ]);
    expect(rig.selected, _cells(<String>['n_reg', 'inc']));
  });

  test('nothing maps: declined with a fixed reason, nothing changed', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    final before = Selection.single(
      const SelectedElement.cell(cellId: 'u_cnt'),
    );
    rig.tab.read(selectedElementProvider.notifier).replace(before);
    for (final path in <String>[
      '$kSourceRangeAluFile:7',
      '$kSourceRangeAluFile:11',
      'rtl/other.v:3',
    ]) {
      final ack = await rig.highlight(path);
      expect(ack.honored, isFalse, reason: path);
      expect(ack.reason, kCxpSourceLinesNotInDesign, reason: path);
      expect(rig.tab.read(selectedElementProvider), before, reason: path);
    }
    expect(rig.frames, 0);
    expect(rig.crossProbes, <bool>[false, false, false]);
  });

  test('no design loaded: declined', () async {
    final rig = _Rig(loaded: false);
    addTearDown(rig.dispose);
    final ack = await rig.highlight('$kSourceRangeAluFile:3');
    expect(ack.honored, isFalse);
    expect(ack.reason, 'No design loaded');
  });

  test('a file that names two sources is declined, never guessed', () async {
    final a = sourceRangeDesign(srcRoot: '/w/a');
    final b = sourceRangeDesign(srcRoot: '/w/b');
    final model = NetlistModel(
      creator: 'hand-written',
      modules: {
        'alu': a.modules['alu']!,
        'counter': b.modules['counter']!.copyWith(
          cells: {
            'n_reg': b.modules['counter']!.cells['n_reg']!.copyWith(
              attributes: const <String, String>{
                'src': '/w/b/rtl/alu.v:3.3-3.36',
              },
            ),
          },
        ),
      },
    );
    final rig = _Rig(model: model);
    addTearDown(rig.dispose);
    final ack = await rig.highlight('$kSourceRangeAluFile:3');
    expect(ack.honored, isFalse);
    expect(ack.reason, kCxpSourceFileAmbiguous);
    expect(rig.selected, isEmpty);
  });

  test('an absolute file outside the open directories is refused', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    for (final path in <String>[
      '/work/$kSourceRangeAluFile:3',
      '/etc/passwd:1-3',
    ]) {
      final ack = await rig.highlight(path);
      expect(ack.honored, isFalse, reason: path);
      expect(ack.reason, isNot(contains('/work')), reason: path);
      expect(ack.reason, isNot(contains('passwd')), reason: path);
    }
    expect(rig.selected, isEmpty);
  });

  test('a path that climbs out, or a file URI, is not a source line', () async {
    final rig = _Rig();
    addTearDown(rig.dispose);
    for (final path in <String>[
      '../$kSourceRangeAluFile:3',
      'file:///work/$kSourceRangeAluFile#L3',
    ]) {
      final ack = await rig.highlight(path);
      // The editor route, which refuses both without opening anything.
      expect(ack.honored, isFalse, reason: path);
      expect(ack.reason, isNot(kCxpSourceLinesNotInDesign), reason: path);
    }
    expect(rig.selected, isEmpty);
  });

  group('showSourceCellsInSchematic', () {
    test('cells of two modules: one scope shown, the rest counted', () {
      final rig = _Rig();
      addTearDown(rig.dispose);
      final result = showSourceCellsInSchematic(
        rig.tab,
        const <SourceRangeCell>[
          SourceRangeCell(module: 'counter', cell: 'n_reg'),
          SourceRangeCell(module: 'alu', cell: 'add_sum'),
          SourceRangeCell(module: 'alu', cell: 'add_sum'),
        ],
      );
      // The scope on screen (the top, alu) wins over pre-order.
      expect(result.outcome, ShowSourceCellsOutcome.shown);
      expect(result.scope!.moduleName, 'alu');
      expect(result.elsewhere, 1);
      expect(rig.selected, _cells(<String>['add_sum']));
    });

    test('only undrawn or unknown cells: nothing maps', () {
      final rig = _Rig();
      addTearDown(rig.dispose);
      final result = showSourceCellsInSchematic(
        rig.tab,
        const <SourceRangeCell>[
          SourceRangeCell(module: 'alu', cell: 'const_tie'),
          SourceRangeCell(module: 'nope', cell: 'x'),
          SourceRangeCell(module: 'alu', cell: 'missing'),
        ],
      );
      expect(result.outcome, ShowSourceCellsOutcome.nothingMaps);
      expect(rig.selected, isEmpty);
    });
  });
}
