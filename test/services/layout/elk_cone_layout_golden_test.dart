// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The layout of a cone that crosses two module boundaries (netcrux#104), as
// the native engine solves it: the fan-in cone of top.g_out at depth 3 in
// `test/fixtures/cone/cone_two_level.json`, drawn as the u_mid frame holding
// the u_mid.u_leaf frame.
//
// Two kinds of check. The structural ones hold for any correct layout and
// come from the drawing rules, not from the engine: each cell inside the
// frame of its module, each frame inside its parent frame, each frame pin on
// its frame's edge on its side, a wire that crosses a frame edge ending at the
// frame pin. The golden (`test/fixtures/cone/cone_two_level.layout.golden`)
// pins the engine's coordinates, so a change to the cone input or the engine
// shows up as a diff; regenerate it with
//
//     flutter test --update-goldens \
//       test/services/layout/elk_cone_layout_golden_test.dart
//
// and name the diff in the commit body.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/layout/netlist_layout.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/services/layout/elk_cone_input.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:netcrux/services/schematic/cone_crossing.dart';
import 'package:netcrux/services/schematic/cone_drawing.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/schematic/schematic_scope_module.dart';

import '../../helpers/elk_ffi_library_gate.dart';

// Not `.json`: every `.json` under test/fixtures is read as a Yosys netlist.
const _golden = 'test/fixtures/cone/cone_two_level.layout.golden';

ConeDrawing _drawing() {
  final model = NetlistModel.fromJson(
    jsonDecode(
          File('test/fixtures/cone/cone_two_level.json').readAsStringSync(),
        )
        as Map<String, Object?>,
  );
  const top = HierarchyNode(path: <String>[], moduleName: 'top');
  const builder = SchematicGraphBuilder();
  final graphs = ConeScopeGraphs(
    model: model,
    scope: top,
    scopeGraph: builder.build(model, top),
    build: (node) => builder.build(model, node),
  );
  final cone = crossingConeMembership(
    graphs,
    const SelectedElement.cell(cellId: 'g_out'),
    mode: ConeOfInfluenceMode.fanin,
    depth: 3,
  );
  return coneDrawing(
    cone,
    graphs,
    moduleOf: (node) => schematicScopeModule(model, node.resolve(model)!),
  )!;
}

void main() {
  test('the two-level cone lays out as nested frames', () {
    if (!requireElkFfiLibrary()) return;
    final drawing = _drawing();
    final solver = NativeElkSolver.open();
    addTearDown(solver.dispose);
    final layout = parseElkConeLayout(
      solver.solve(jsonEncode(buildElkConeLayoutInput(drawing.scopes))),
    );

    _expectStructure(drawing, layout);

    final text =
        '${const JsonEncoder.withIndent('  ').convert(layout.toJson())}\n';
    final file = File(_golden);
    if (autoUpdateGoldenFiles) file.writeAsStringSync(text);
    expect(
      text,
      file.readAsStringSync(),
      reason: 'the cone layout changed; regenerate $_golden (see the header)',
    );
  });
}

void _expectStructure(ConeDrawing drawing, NetlistLayout layout) {
  const eps = 0.001;
  bool inside(String inner, String outer) {
    final a = layout.findNode(inner)!.bounds;
    final b = layout.findNode(outer)!.bounds;
    return a.x >= b.x - eps &&
        a.y >= b.y - eps &&
        a.x + a.width <= b.x + b.width + eps &&
        a.y + a.height <= b.y + b.height + eps;
  }

  // Every drawn cell and frame has a node.
  for (final cell in drawing.graph.cells) {
    expect(layout.findNode(cell.id), isNotNull, reason: cell.id);
  }
  for (final frame in drawing.frames) {
    expect(layout.findNode(frame.id), isNotNull, reason: frame.id);
  }

  // Each frame inside its parent frame; each cell inside its module's frame.
  expect(inside('top.u_mid.u_leaf', 'u_mid'), isTrue);
  expect(inside('top.u_mid.g_and', 'u_mid'), isTrue);
  expect(inside('top.u_mid.u_leaf.g_leaf', 'top.u_mid.u_leaf'), isTrue);
  expect(inside('top.u_mid.g_and', 'top.u_mid.u_leaf'), isFalse);
  expect(inside('g_out', 'u_mid'), isFalse);
  expect(inside('g_in', 'u_mid'), isFalse);

  // Each frame pin on its frame's edge: an input on the west edge, an
  // output on the east.
  for (final frame in drawing.frames) {
    final node = layout.findNode(frame.id)!;
    for (final pin in frame.pins) {
      final box = node.ports[pin.id];
      expect(box, isNotNull, reason: pin.id);
      if (pin.side == SchematicPortSide.west) {
        expect(box!.x + box.width, closeTo(0, eps), reason: pin.id);
      } else {
        expect(box!.x, closeTo(node.bounds.width, eps), reason: pin.id);
      }
    }
  }

  // A wire across a frame edge ends at the frame pin: e_8_0 leaves u_mid's
  // east pin y; mid's e_5_0 arrives at it from inside.
  final frame = layout.findNode('u_mid')!;
  final y = frame.ports['u_mid:y']!;
  final pinRight = frame.bounds.x + y.x + y.width;
  final pinLeft = frame.bounds.x + y.x;
  final pinMid = frame.bounds.y + y.y + y.height / 2;
  final out = layout.findEdge('e_8_0')!.points.first;
  expect(out.x, inInclusiveRange(pinLeft - eps, pinRight + eps));
  expect(out.y, closeTo(pinMid, eps));
  final into = layout.findEdge('@top.u_mid/e_5_0')!.points.last;
  expect(into.x, inInclusiveRange(pinLeft - eps, pinRight + eps));
  expect(into.y, closeTo(pinMid, eps));
}
