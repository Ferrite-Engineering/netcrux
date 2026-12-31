// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// crossingConeOverlayMarks: each scope's overlay marks moved to the ids a
// cone drawn across module boundaries gives that scope's elements. The
// drawing is written out by hand after `docs/ARCHITECTURE.md` §6.6's id
// rules: the cone climbed from `top.u_mid` (module mid) into `top` and down
// into `top.u_mid.u_leaf` (module leaf). So top is drawn at the root, its
// cells as `top.<cell>` and its ports as `port:@top/<name>`; mid, the own
// scope, keeps its ids inside the frame `top.u_mid`; leaf is in the frame
// `u_leaf`, its cells `top.u_mid.u_leaf.<cell>`, its wires drawn as net -2.

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/port_direction.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/element_origin.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/services/overlay/net_overlay_cone_marks.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

const _top = HierarchyNode(path: <String>[], moduleName: 'top');
const _mid = HierarchyNode(path: <String>['u_mid'], moduleName: 'mid');
const _leaf = HierarchyNode(
  path: <String>['u_mid', 'u_leaf'],
  moduleName: 'leaf',
);
const _other = HierarchyNode(path: <String>['u_other'], moduleName: 'mid');

SchematicPort _pin(String id, String name, PortDirection direction) =>
    SchematicPort(
      id: id,
      name: name,
      direction: direction,
      side: direction == PortDirection.input
          ? SchematicPortSide.west
          : SchematicPortSide.east,
    );

final _cone = ConeViewExtent(
  request: const ConeViewRequest(
    scope: _mid,
    root: SelectedElement.cell(cellId: 'g_and'),
  ),
  scopeCellCount: 2,
  frames: <ConeFrame>[
    ConeFrame(
      id: 'top.u_mid',
      instanceName: 'u_mid',
      moduleName: 'mid',
      scope: _mid,
      pins: <SchematicPort>[
        _pin('top.u_mid:a', 'a', PortDirection.input),
        _pin('top.u_mid:y', 'y', PortDirection.output),
      ],
    ),
    ConeFrame(
      id: 'u_leaf',
      instanceName: 'u_leaf',
      moduleName: 'leaf',
      scope: _leaf,
      parentId: 'top.u_mid',
      pins: <SchematicPort>[_pin('u_leaf:i', 'i', PortDirection.input)],
    ),
  ],
  origins: const <String, ElementOrigin>{
    'top.g_in': ElementOrigin(scope: _top, localId: 'g_in'),
    'top.u_mid': ElementOrigin(scope: _top, localId: 'u_mid'),
    'port:@top/x0': ElementOrigin(scope: _top, localId: 'port:x0'),
    '@top/e_7_0': ElementOrigin(scope: _top, localId: 'e_7_0', localNetId: 7),
    'top.u_mid.u_leaf.g_leaf': ElementOrigin(scope: _leaf, localId: 'g_leaf'),
    '@top.u_mid.u_leaf/e_2_0': ElementOrigin(
      scope: _leaf,
      localId: 'e_2_0',
      localNetId: 2,
    ),
  },
);

const _graph = SchematicGraph(
  moduleName: 'mid',
  cells: <SchematicCell>[],
  boundaryPorts: <SchematicBoundaryPort>[],
  edges: <SchematicEdge>[
    SchematicEdge(
      id: '@top/e_7_0',
      sourcePortId: 'top.g_in:Y',
      targetPortId: 'top.u_mid:a',
      netId: -1,
    ),
    SchematicEdge(
      id: '@top.u_mid.u_leaf/e_2_0',
      sourcePortId: 'u_leaf:i',
      targetPortId: 'top.u_mid.u_leaf.g_leaf:A',
      netId: -2,
    ),
    SchematicEdge(
      id: 'e_6_0',
      sourcePortId: 'g_and:Y',
      targetPortId: 'u_leaf:i',
      netId: 6,
    ),
  ],
);

NetOverlayLook _look(int color, {String? message}) => NetOverlayLook(
  color: color,
  severity: message == null ? null : NetOverlaySeverity.warning,
  notes: message == null
      ? const <NetOverlayNote>[]
      : <NetOverlayNote>[
          NetOverlayNote(
            severity: NetOverlaySeverity.warning,
            message: message,
          ),
        ],
);

NetOverlayScopeMarks _marks(Map<HierarchyNode, NetOverlayScopeMarks> scopes) =>
    crossingConeOverlayMarks(
      NetOverlayResolution(scopes: scopes),
      scope: _mid,
      cone: _cone,
      graph: _graph,
    );

void main() {
  test('the own scope keeps its ids; its ports become its frame pins', () {
    final marks = _marks(<HierarchyNode, NetOverlayScopeMarks>{
      _mid: NetOverlayScopeMarks(
        cells: <String, NetOverlayLook>{'g_and': _look(1)},
        pins: <String, NetOverlayLook>{'g_and:Y': _look(2)},
        ports: <String, NetOverlayLook>{
          'port:a': _look(3),
          // Not a pin the cone uses on the frame: not drawn.
          'port:b': _look(4),
        },
        nets: <int, NetOverlayLook>{6: _look(5)},
      ),
    });
    expect(marks.cells, <String, NetOverlayLook>{'g_and': _look(1)});
    expect(marks.pins, <String, NetOverlayLook>{
      'g_and:Y': _look(2),
      'top.u_mid:a': _look(3),
    });
    expect(marks.ports, isEmpty);
    expect(marks.nets, <int, NetOverlayLook>{6: _look(5)});
  });

  test('the scope above: drawn cells, pins, ports and nets', () {
    final marks = _marks(<HierarchyNode, NetOverlayScopeMarks>{
      _top: NetOverlayScopeMarks(
        cells: <String, NetOverlayLook>{
          'g_in': _look(1),
          // The instance the cone climbed out of is its frame.
          'u_mid': _look(2),
          // A cell the cone does not draw.
          'g_out': _look(3),
        },
        pins: <String, NetOverlayLook>{'g_in:Y': _look(4)},
        ports: <String, NetOverlayLook>{'port:x0': _look(5)},
        nets: <int, NetOverlayLook>{7: _look(6), 8: _look(7)},
      ),
    });
    expect(marks.cells, <String, NetOverlayLook>{
      'top.g_in': _look(1),
      'top.u_mid': _look(2),
    });
    expect(marks.pins, <String, NetOverlayLook>{'top.g_in:Y': _look(4)});
    expect(marks.ports, <String, NetOverlayLook>{'port:@top/x0': _look(5)});
    expect(marks.nets, <int, NetOverlayLook>{-1: _look(6)});
  });

  test('a module entered: its cells and nets inside its frame', () {
    final marks = _marks(<HierarchyNode, NetOverlayScopeMarks>{
      _leaf: NetOverlayScopeMarks(
        cells: <String, NetOverlayLook>{'g_leaf': _look(1)},
        pins: <String, NetOverlayLook>{'g_leaf:A': _look(2)},
        ports: <String, NetOverlayLook>{'port:i': _look(3)},
        nets: <int, NetOverlayLook>{2: _look(4)},
      ),
      // A scope the cone does not draw marks nothing.
      _other: NetOverlayScopeMarks(
        cells: <String, NetOverlayLook>{'g_and': _look(9)},
      ),
    });
    expect(marks.cells, <String, NetOverlayLook>{
      'top.u_mid.u_leaf.g_leaf': _look(1),
    });
    expect(marks.pins, <String, NetOverlayLook>{
      'top.u_mid.u_leaf.g_leaf:A': _look(2),
      'u_leaf:i': _look(3),
    });
    expect(marks.ports, isEmpty);
    expect(marks.nets, <int, NetOverlayLook>{-2: _look(4)});
  });

  test('two marks on one frame pin are layered, the outer scope first', () {
    // mid's pin i of its instance u_leaf and leaf's port i are both drawn
    // as the pin u_leaf:i.
    final marks = _marks(<HierarchyNode, NetOverlayScopeMarks>{
      _leaf: NetOverlayScopeMarks(
        ports: <String, NetOverlayLook>{
          'port:i': _look(0xff0000ff, message: 'inner'),
        },
      ),
      _mid: const NetOverlayScopeMarks(
        pins: <String, NetOverlayLook>{
          'u_leaf:i': NetOverlayLook(
            color: 0xffff0000,
            label: 'outer',
            severity: NetOverlaySeverity.error,
            notes: <NetOverlayNote>[
              NetOverlayNote(
                severity: NetOverlaySeverity.error,
                message: 'outer',
              ),
            ],
          ),
        },
      ),
    });
    final look = marks.pins['u_leaf:i']!;
    // leaf is inside mid's frame: mid's mark first, leaf's on top.
    expect(look.color, 0xff0000ff);
    expect(look.label, 'outer');
    expect(look.severity, NetOverlaySeverity.error);
    expect(look.notes.map((n) => n.message), <String>['outer', 'inner']);
  });

  test('no marks in any drawn scope gives empty marks', () {
    expect(
      _marks(<HierarchyNode, NetOverlayScopeMarks>{
        _other: NetOverlayScopeMarks(
          cells: <String, NetOverlayLook>{'g_and': _look(1)},
        ),
      }).isEmpty,
      isTrue,
    );
  });
}
