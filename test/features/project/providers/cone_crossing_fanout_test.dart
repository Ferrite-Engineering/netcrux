// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A cone view drawn across module boundaries draws a net of another module
// that is too wide to route as that module's cone of one scope does: its
// first sinks with wires, the rest in a summary box, in the frame of that
// module, through currentLaidOutGraphProvider and the native engine.
//
// `test/fixtures/cone/cone_fanout_clock.json`, by hand: top's g_out is
// driven by u_regs (module regs), whose y is the AND of four flops q0 to q3
// on one clock (regs' net 2, from its port clk). The fan-in cone of g_out at
// depth 8 enters u_regs and reaches every flop and the port clk, so the four
// clock wires are in the cone. With the limit at 2, the first two sinks in
// natural order (q0:CLK, q1:CLK) keep their wires and q2:CLK and q3:CLK go
// into one box of type $dff, driven by the pin clk on u_regs's frame.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';

import '../../../helpers/elk_ffi_library_gate.dart';

NetlistModel? _injected;
AppSettings _settings = const AppSettings.defaults();

class _StubLoadedNetlist extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => _injected;
}

class _StubSettings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => _settings;
}

/// Solves a cone across module boundaries on the native engine, in this
/// isolate, and turns the result into the layout with the provider's own
/// parse.
class _NativeConeService extends ElkLayoutService {
  @override
  Future<NetlistLayout> layoutCone(
    Map<String, Object?> input,
    NetlistLayout Function(String resultJson) parse,
  ) async {
    final solver = NativeElkSolver.open();
    try {
      return parse(solver.solve(jsonEncode(input)));
    } finally {
      solver.dispose();
    }
  }
}

void main() {
  late ProviderContainer container;

  setUp(() {
    _injected = NetlistModel.fromJson(
      jsonDecode(
            File(
              'test/fixtures/cone/cone_fanout_clock.json',
            ).readAsStringSync(),
          )
          as Map<String, Object?>,
    );
    container = ProviderContainer(
      overrides: <Override>[
        elkLayoutServiceProvider.overrideWithValue(_NativeConeService()),
        loadedNetlistProvider.overrideWith(_StubLoadedNetlist.new),
        appSettingsProvider.overrideWith(_StubSettings.new),
      ],
    );
    addTearDown(container.dispose);
    container.read(hierarchyTreeProvider.notifier).setModel(_injected);
  });

  Future<LaidOutGraph> coneOfGOut() async {
    await container.read(appSettingsProvider.future);
    container
        .read(coneViewProvider.notifier)
        .show(
          ConeViewRequest(
            scope: container.read(hierarchyTreeProvider).selected!,
            root: const SelectedElement.cell(cellId: 'g_out'),
            depth: 8,
          ),
        );
    final sub = container.listen<AsyncValue<LaidOutGraph>>(
      currentLaidOutGraphProvider,
      (previous, next) {},
    );
    addTearDown(sub.close);
    return await container.read(currentLaidOutGraphProvider.future);
  }

  test('a wide clock in a frame draws its first sinks and a box', () async {
    if (!requireElkFfiLibrary()) return;
    _settings = const AppSettings.defaults().copyWith(fanoutSummaryLimit: 2);
    final result = await coneOfGOut();

    expect(result.cone?.frames.map((f) => f.id), <String>['u_regs']);
    final summary = result.layout.fanoutSummaries.single;
    expect(summary.sinkPortIds, <String>[
      'top.u_regs.q2:CLK',
      'top.u_regs.q3:CLK',
    ]);
    expect(summary.groupBy, FanoutGroupBy.cellType);
    expect(summary.groupKey, r'$dff');
    expect(summary.driverPortId, 'u_regs:clk');
    // A net of another module is drawn under the negative id the drawing
    // gave it, and the box's wire is a wire of that net.
    expect(summary.netId, isNegative);
    expect(summary.wireId, 'e_${summary.netId}_fanout0');

    // Each wire the box stands for is the drawn wire to its sink, a wire of
    // that same drawn net, with no route of its own.
    for (final (i, edgeId) in summary.edgeIds.indexed) {
      final edge = result.graph.findEdge(edgeId)!;
      expect(edge.targetPortId, summary.sinkPortIds[i]);
      expect(edge.netId, summary.netId);
      expect(result.layout.findEdge(edgeId), isNull, reason: edgeId);
    }
    // The first two sinks keep their routed wires.
    for (final sink in <String>['top.u_regs.q0:CLK', 'top.u_regs.q1:CLK']) {
      final edge = result.graph.edges.singleWhere(
        (e) => e.targetPortId == sink,
      );
      expect(edge.netId, summary.netId);
      expect(result.layout.findEdge(edge.id), isNotNull, reason: sink);
    }

    // The box lies inside the frame of u_regs, and its wire is routed.
    final frame = result.layout.findNode('u_regs')!.bounds;
    final box = result.layout.findNode(summary.id)!.bounds;
    expect(box.x, greaterThanOrEqualTo(frame.x));
    expect(box.y, greaterThanOrEqualTo(frame.y));
    expect(box.x + box.width, lessThanOrEqualTo(frame.x + frame.width));
    expect(box.y + box.height, lessThanOrEqualTo(frame.y + frame.height));
    expect(result.layout.findEdge(summary.wireId)?.points, isNotEmpty);

    // A row of the box's list names the sink in its own scope.
    const regs = HierarchyNode(path: <String>['u_regs'], moduleName: 'regs');
    expect(
      result.cone!.place(
        const SelectedElement.port(
          cellId: 'top.u_regs.q3',
          portId: 'top.u_regs.q3:CLK',
          portName: 'CLK',
        ),
      ),
      const SelectedElement.port(
        cellId: 'top.u_regs.q3',
        portId: 'top.u_regs.q3:CLK',
        portName: 'CLK',
        origin: ElementOrigin(scope: regs, localId: 'q3'),
      ),
    );
  });

  test('with the limit off the clock stays unrouted, with no box', () async {
    if (!requireElkFfiLibrary()) return;
    _settings = const AppSettings.defaults().copyWith(fanoutSummaryLimit: 0);
    final result = await coneOfGOut();

    expect(result.cone?.frames.map((f) => f.id), <String>['u_regs']);
    expect(result.layout.fanoutSummaries, isEmpty);
    // Four wires are under the unrouted-net cap of a scope with boxes off
    // (`highFanoutEdgeCap`, 32), so every clock wire keeps its route.
    for (final i in <int>[0, 1, 2, 3]) {
      final edge = result.graph.edges.singleWhere(
        (e) => e.targetPortId == 'top.u_regs.q$i:CLK',
      );
      expect(result.layout.findEdge(edge.id), isNotNull);
    }
  });
}
