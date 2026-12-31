// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A tab's overlay files: a load adds a file and a malformed one leaves the
// list; every item that resolves nowhere is a Diagnostics line in the form
// the drawer parses; a reload of the design keeps the overlay and places it
// again; the canvas marks follow the scope the hierarchy shows; and a file
// gone at restore is said. Targets are `spec/fixtures/counter.json`'s, by
// hand: `top.q_reg` is a cell of `top`, `u_inc` an instance of `inc`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/bounding_box.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/layout/node_position.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/overlay/providers/net_overlay_providers.dart';
import 'package:netcrux/features/overlay/services/net_overlay_loader.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/elaboration_diagnostics_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/overlay/net_overlay_file.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

NetlistModel _counter() => NetlistModel.fromJson(
  jsonDecode(File('spec/fixtures/counter.json').readAsStringSync())
      as Map<String, Object?>,
);

/// The design the fake pipeline "elaborates"; a test swaps it and
/// invalidates the provider, as a reload does.
NetlistModel? _design;

class _FakeNetlist extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => _design;
}

/// Lays a cone across module boundaries out with no geometry: the marks
/// are read from the drawing, not from where the engine puts it.
class _NoGeometryLayout extends ElkLayoutService {
  @override
  Future<NetlistLayout> layoutCone(
    Map<String, Object?> input,
    NetlistLayout Function(String resultJson) parse,
  ) async => const NetlistLayout(
    nodes: <NodePosition>[],
    edges: <EdgeRoute>[],
    bounds: BoundingBox(x: 0, y: 0, width: 0, height: 0),
  );
}

const String _overlay = '''
{
  "version": 1,
  "source": "lint",
  "items": [
    {"kind": "cell", "path": "top.q_reg", "color": "#ff0000",
     "severity": "error", "message": "latch inferred"},
    {"kind": "cell", "path": "top.missing", "color": "#ff0000"},
    {"kind": "cell", "path": "top.u_inc.only_in_v2", "color": "#00ff00"}
  ]
}
''';

void main() {
  late ProviderContainer container;
  late Map<String, String> files;

  setUp(() {
    _design = _counter();
    files = <String, String>{'/r/lint.json': _overlay};
    container = ProviderContainer(
      overrides: [
        loadedNetlistProvider.overrideWith(_FakeNetlist.new),
        elkLayoutServiceProvider.overrideWithValue(_NoGeometryLayout()),
      ],
    );
    container.read(netOverlayFilesProvider.notifier).reader = (path) async {
      final text = files[path];
      if (text == null) {
        throw const NetOverlayLoadException('the overlay is not a file here');
      }
      try {
        return NetOverlaySource(path: path, document: parseNetOverlay(text));
      } on NetOverlayFormatException catch (e) {
        throw NetOverlayLoadException(e.toString(), line: e.line);
      }
    };
  });
  tearDown(() => container.dispose());

  Future<void> designLoaded() async {
    final model = await container.read(loadedNetlistProvider.future);
    container.read(hierarchyTreeProvider.notifier).setModel(model);
  }

  test('a load adds the file and places its items', () async {
    await designLoaded();
    final outcome = await loadNetOverlayIntoTab(container, '/r/lint.json');
    expect(outcome, (refused: null, refusedLine: null, placed: 1, total: 3));
    expect(container.read(netOverlayFilesProvider.notifier).paths, [
      '/r/lint.json',
    ]);
    final marks = container.read(netOverlayScopeMarksProvider)!;
    expect(marks.cells.keys, ['q_reg']);
    expect(marks.cells['q_reg']!.notes.single.message, 'latch inferred');
  });

  test('a malformed file is refused naming its line, the list kept', () async {
    await designLoaded();
    await loadNetOverlayIntoTab(container, '/r/lint.json');
    files['/r/bad.json'] =
        '{"version": 1, "items": [\n{"kind": "cell", "path": "top.q",\n'
        '"width": 0}]}';
    List<String>? persisted;
    final outcome = await loadNetOverlayIntoTab(
      container,
      '/r/bad.json',
      persist: (paths) async => persisted = paths,
    );
    expect(outcome.refused, startsWith('line 3: "width" is 0'));
    expect(outcome.refusedLine, 3);
    expect(persisted, isNull);
    expect(container.read(netOverlayFilesProvider.notifier).paths, [
      '/r/lint.json',
    ]);
  });

  test('loading the same file again reads it in place', () async {
    await designLoaded();
    await loadNetOverlayIntoTab(container, '/r/lint.json');
    files['/r/lint.json'] =
        '{"version": 1, "items": [{"kind": "cell", "path": "u_inc", '
        '"color": "#0000ff"}]}';
    List<String>? persisted;
    await loadNetOverlayIntoTab(
      container,
      '/r/lint.json',
      persist: (paths) async => persisted = paths,
    );
    expect(persisted, ['/r/lint.json']);
    expect(container.read(netOverlayScopeMarksProvider)!.cells.keys, [
      'u_inc',
    ]);
  });

  test('unresolved items are Diagnostics lines naming file and line', () async {
    await designLoaded();
    await loadNetOverlayIntoTab(container, '/r/lint.json');
    final diagnostics = container.read(elaborationDiagnosticsProvider);
    final mine = diagnostics.where((d) => d.filePath == '/r/lint.json');
    expect(mine.map((d) => (d.line, d.severity)), [
      (7, YosysDiagnosticSeverity.warning),
      (8, YosysDiagnosticSeverity.warning),
    ]);
    expect(mine.first.message, contains('overlay item 2 (cell top.missing)'));
    expect(mine.first.message, contains('the design has no cell top.missing'));
  });

  test('a reload keeps the overlay and places it in the new design', () async {
    await designLoaded();
    await loadNetOverlayIntoTab(container, '/r/lint.json');
    expect(container.read(netOverlayResolutionProvider).resolvedCount, 1);

    // The sources changed: the new netlist has a cell the overlay named and
    // the old one lacked.
    final json =
        jsonDecode(File('spec/fixtures/counter.json').readAsStringSync())
            as Map<String, Object?>;
    final inc =
        (json['modules']! as Map<String, Object?>)['inc']!
            as Map<String, Object?>;
    (inc['cells']! as Map<String, Object?>)['only_in_v2'] = <String, Object?>{
      'type': r'$not',
      'port_directions': <String, Object?>{'A': 'input', 'Y': 'output'},
      'connections': <String, Object?>{
        'A': <int>[2],
        'Y': <int>[4],
      },
    };
    _design = NetlistModel.fromJson(json);
    container.invalidate(loadedNetlistProvider);
    await designLoaded();

    expect(container.read(netOverlayFilesProvider.notifier).paths, [
      '/r/lint.json',
    ]);
    final resolution = container.read(netOverlayResolutionProvider);
    expect(resolution.resolvedCount, 2);
    expect(resolution.unresolved.single.item.path, 'top.missing');
  });

  test('the canvas marks follow the scope the hierarchy shows', () async {
    files['/r/inc.json'] =
        '{"version": 1, "items": [{"kind": "cell", '
        r'"path": "top.u_inc.$add$inc.v:3$1", "color": "#0000ff"}]}';
    await designLoaded();
    await loadNetOverlayIntoTab(container, '/r/inc.json');
    expect(container.read(netOverlayScopeMarksProvider), isNull);
    final model = container.read(loadedNetlistProvider).value!;
    container
        .read(hierarchyTreeProvider.notifier)
        .selectScope(HierarchyNode.rootOf(model)!.child(model, 'u_inc')!);
    expect(container.read(netOverlayScopeMarksProvider)!.cells.keys, [
      r'$add$inc.v:3$1',
    ]);
  });

  test('a crossing cone draws the marks inside its frames', () async {
    // The fan-in cone of top.q_reg at depth 3 follows D out of u_inc's y
    // into inc, through its adder and back out of its a: top is drawn at
    // the root with u_inc as the frame `u_inc`, and inc's adder is drawn as
    // `top.u_inc.$add$inc.v:3$1` inside it. inc's net a (bits 2 and 3)
    // reaches the adder's A on wires `@top.u_inc/e_2_0` and
    // `@top.u_inc/e_3_0`, each drawn under a net id of its own.
    files['/r/cone.json'] =
        '{"version": 1, "items": [ '
        '{"kind": "cell", "path": "top.q_reg", "color": "#ff0000"}, '
        r'{"kind": "cell", "path": "top.u_inc.$add$inc.v:3$1", '
        '"color": "#0000ff", "severity": "error", "message": "overflow"}, '
        '{"kind": "net", "path": "top.u_inc.a", "color": "#00ff00"}]}';
    await designLoaded();
    await loadNetOverlayIntoTab(container, '/r/cone.json');
    final scope = container.read(hierarchyTreeProvider).selected!;
    container
        .read(coneViewProvider.notifier)
        .show(
          ConeViewRequest(
            scope: scope,
            root: const SelectedElement.cell(cellId: 'q_reg'),
            depth: 3,
          ),
        );
    final sub = container.listen<AsyncValue<LaidOutGraph>>(
      currentLaidOutGraphProvider,
      (previous, next) {},
    );
    addTearDown(sub.close);
    final laidOut = await container.read(currentLaidOutGraphProvider.future);
    final frame = laidOut.cone!.frames.single;
    expect(frame.id, 'u_inc');

    final marks = container.read(netOverlayScopeMarksProvider)!;
    const adder = r'top.u_inc.$add$inc.v:3$1';
    expect(marks.cells.keys, unorderedEquals(<String>['q_reg', adder]));
    expect(marks.cells[adder]!.notes.single.message, 'overflow');
    // The adder is drawn in u_inc's frame: it is inc's own adder.
    expect(laidOut.cone!.origins[adder]!.scope, frame.scope);
    expect(laidOut.cone!.origins[adder]!.localId, r'$add$inc.v:3$1');
    expect(laidOut.graph.cells.map((c) => c.id), contains(adder));
    // inc's net a is marked by the drawn nets of its two wires.
    final drawnNets = <int>{
      laidOut.graph.findEdge('@top.u_inc/e_2_0')!.netId,
      laidOut.graph.findEdge('@top.u_inc/e_3_0')!.netId,
    };
    expect(drawnNets, hasLength(2));
    expect(drawnNets.every((n) => n < 0), isTrue);
    expect(marks.nets.keys.toSet(), drawnNets);

    // Stay in this scope: one scope again, and top's own marks only.
    container.read(coneViewProvider.notifier).setStayInScope(true);
    await container.read(currentLaidOutGraphProvider.future);
    expect(container.read(netOverlayScopeMarksProvider)!.cells.keys, [
      'q_reg',
    ]);
  });

  test('a file gone at restore is kept and said in Diagnostics', () async {
    await designLoaded();
    await container.read(netOverlayFilesProvider.notifier).restore(<String>[
      '/r/lint.json',
      '/r/gone.json',
    ]);
    expect(container.read(netOverlayFilesProvider.notifier).paths, [
      '/r/lint.json',
      '/r/gone.json',
    ]);
    final lines = container.read(netOverlayDiagnosticLinesProvider);
    expect(
      lines,
      contains(
        '/r/gone.json:1: Warning: overlay not loaded: the overlay is not a '
        'file here',
      ),
    );
    container.read(netOverlayFilesProvider.notifier).clear();
    expect(container.read(netOverlayDiagnosticLinesProvider), isEmpty);
    expect(container.read(netOverlayScopeMarksProvider), isNull);
  });

  test('the real reader refuses a missing file and names a bad line', () async {
    final dir = Directory.systemTemp.createTempSync('netcrux_overlay_');
    addTearDown(() => dir.deleteSync(recursive: true));
    await expectLater(
      readNetOverlayFile('${dir.path}/none.json'),
      throwsA(
        isA<NetOverlayLoadException>().having((e) => e.line, 'line', isNull),
      ),
    );
    final bad = File('${dir.path}/bad.json')
      ..writeAsStringSync('{\n  "version": 1,\n  "items": 3\n}');
    await expectLater(
      readNetOverlayFile(bad.path),
      throwsA(
        isA<NetOverlayLoadException>().having((e) => e.line, 'line', 3),
      ),
    );
    // Inputs the reader once let through as raw Dart errors: each is now a
    // refusal with its line.
    final huge = File('${dir.path}/huge.json')
      ..writeAsStringSync(
        '{"version": 1,\n "items": [{"bit":\n 1e2, "n":\n'
        ' 99999999999999999999}]}',
      );
    await expectLater(
      readNetOverlayFile(huge.path),
      throwsA(
        isA<NetOverlayLoadException>().having((e) => e.line, 'line', 4),
      ),
    );
    final escape = File('${dir.path}/escape.json')
      ..writeAsStringSync('{"version": 1,\n "source": "\\u-001", "items": []}');
    await expectLater(
      readNetOverlayFile(escape.path),
      throwsA(
        isA<NetOverlayLoadException>().having((e) => e.line, 'line', 2),
      ),
    );
  });

  group('a restore still reading when something else changes the list', () {
    late Map<String, Completer<NetOverlaySource>> pending;
    setUp(() {
      pending = <String, Completer<NetOverlaySource>>{};
      final notifier = container.read(netOverlayFilesProvider.notifier);
      final immediate = notifier.reader;
      notifier.reader = (path) {
        final gate = pending[path];
        return gate == null ? immediate(path) : gate.future;
      };
    });

    NetOverlaySource sourceOf(String path) => NetOverlaySource(
      path: path,
      document: parseNetOverlay('{"version": 1, "items": []}'),
    );

    test('keeps a file loaded meanwhile, after the restored ones', () async {
      final notifier = container.read(netOverlayFilesProvider.notifier);
      pending['/r/slow.json'] = Completer<NetOverlaySource>();
      final restoring = notifier.restore(<String>['/r/slow.json']);
      await notifier.load('/r/lint.json');
      pending['/r/slow.json']!.complete(sourceOf('/r/slow.json'));
      await restoring;
      expect(notifier.paths, ['/r/slow.json', '/r/lint.json']);
    });

    test('drops its result after a clear or a newer restore', () async {
      final notifier = container.read(netOverlayFilesProvider.notifier);
      pending['/r/slow.json'] = Completer<NetOverlaySource>();
      var restoring = notifier.restore(<String>['/r/slow.json']);
      notifier.clear();
      pending['/r/slow.json']!.complete(sourceOf('/r/slow.json'));
      await restoring;
      expect(notifier.paths, isEmpty);

      pending['/r/slow.json'] = Completer<NetOverlaySource>();
      restoring = notifier.restore(<String>['/r/slow.json']);
      await notifier.restore(<String>['/r/lint.json']);
      pending['/r/slow.json']!.complete(sourceOf('/r/slow.json'));
      await restoring;
      expect(notifier.paths, ['/r/lint.json']);
    });

    test('drops its result when the tab closed meanwhile', () async {
      final tab = ProviderContainer();
      final notifier = tab.read(netOverlayFilesProvider.notifier);
      final gate = Completer<NetOverlaySource>();
      notifier.reader = (path) => gate.future;
      final restoring = notifier.restore(<String>['/r/slow.json']);
      tab.dispose();
      gate.complete(sourceOf('/r/slow.json'));
      await expectLater(restoring, completes);
    });
  });
}
