// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Which nets a tab asks WaveCrux about, under which paths, and where their
// values go. The design is a hand-written Yosys netlist; the expected paths
// follow CXP §9.13.2 (dot-separated, rooted at the design top).

import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/layout/edge_route.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/features/waveform_values/waveform_value_targets.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:netcrux/services/yosys/streaming_yosys_json_reader.dart';

import '../../helpers/flattened_scope.dart';

const String _netlist = r'''
{
  "creator": "hand-written",
  "modules": {
    "top": {
      "attributes": {"top": "00000000000000000000000000000001"},
      "ports": {
        "a": {"direction": "input", "bits": [2]},
        "y": {"direction": "output", "bits": [3]}
      },
      "cells": {
        "u_not": {
          "hide_name": 0, "type": "$not", "parameters": {}, "attributes": {},
          "port_directions": {"A": "input", "Y": "output"},
          "connections": {"A": [2], "Y": [3]}
        },
        "u_sub": {
          "hide_name": 0, "type": "sub", "parameters": {}, "attributes": {},
          "port_directions": {"i": "input", "o": "output"},
          "connections": {"i": [3], "o": [4]}
        }
      },
      "netnames": {
        "a": {"hide_name": 0, "bits": [2], "attributes": {}},
        "y": {"hide_name": 0, "bits": [3], "attributes": {}},
        "y_alias": {"hide_name": 0, "bits": [3], "attributes": {}},
        "$auto$internal": {"hide_name": 1, "bits": [4], "attributes": {}},
        "unused": {"hide_name": 0, "bits": [9], "attributes": {}}
      }
    },
    "sub": {
      "attributes": {},
      "ports": {
        "i": {"direction": "input", "bits": [2]},
        "o": {"direction": "output", "bits": [3]}
      },
      "cells": {
        "u_inv": {
          "hide_name": 0, "type": "$not", "parameters": {}, "attributes": {},
          "port_directions": {"A": "input", "Y": "output"},
          "connections": {"A": [2], "Y": [3]}
        }
      },
      "netnames": {
        "i": {"hide_name": 0, "bits": [2], "attributes": {}},
        "o": {"hide_name": 0, "bits": [3], "attributes": {}}
      }
    }
  }
}
''';

void main() {
  final model = const StreamingYosysJsonReader().parse(_netlist);
  final top = HierarchyNode.rootOf(model)!;

  List<String> pathsFor(HierarchyNode scope) {
    final laidOut = placeAndRoute(
      const SchematicGraphBuilder().build(model, scope),
    );
    return waveformValueTargets(
      model: model,
      scope: scope,
      laidOut: laidOut,
    ).map((t) => t.path).toList();
  }

  test('the named nets drawn in the top scope, rooted at the top: no '
      r'$-name, no undrawn net, one name per wire', () {
    expect(pathsFor(top), <String>['top.a', 'top.y']);
  });

  test('a child scope names its instance path', () {
    final sub = top.child(model, 'u_sub')!;
    expect(pathsFor(sub), <String>['top.u_sub.i', 'top.u_sub.o']);
  });

  test('nothing while the layout is of another scope', () {
    final sub = top.child(model, 'u_sub')!;
    final topLayout = placeAndRoute(
      const SchematicGraphBuilder().build(model, top),
    );
    expect(
      waveformValueTargets(model: model, scope: sub, laidOut: topLayout),
      isEmpty,
    );
  });

  test('the anchor is the middle of the longest segment', () {
    const edge = EdgeRoute(
      id: 'e_2_0',
      points: <LayoutPoint>[
        LayoutPoint(0, 0),
        LayoutPoint(10, 0),
        LayoutPoint(10, 40),
        LayoutPoint(14, 40),
      ],
    );
    expect(waveformValueAnchor(edge), const Offset(10, 20));
  });

  test('on-screen targets go first, each group in its own order', () {
    const a = WaveformValueTarget(
      netName: 'a',
      path: 'top.a',
      anchor: Offset.zero,
    );
    const b = WaveformValueTarget(
      netName: 'b',
      path: 'top.b',
      anchor: Offset(50, 0),
    );
    const c = WaveformValueTarget(
      netName: 'c',
      path: 'top.c',
      anchor: Offset(60, 0),
    );
    expect(
      visibleTargetsFirst(const [a, b, c], const Rect.fromLTRB(40, -1, 70, 1)),
      const [b, c, a],
    );
    expect(visibleTargetsFirst(const [a, b, c], null), const [a, b, c]);
  });
}
