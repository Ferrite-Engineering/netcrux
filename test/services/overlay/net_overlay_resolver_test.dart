// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Overlay items placed in a design. Expected targets are derived by hand:
//
// `spec/fixtures/counter.json`: `top` has input ports `clk` (bit 2) and `a`
// (bits 3, 4), output `y` (bits 5, 6); the instance `u_inc` (module `inc`,
// whose cell is `$add$inc.v:3$1`) drives net `n` (bits 7, 8, declared
// `[1:0]`) from its pin `y`; the register `q_reg` (`$dff`) takes `D` from `n`
// and drives `y` from `Q` (bits 5, 6); `spare` (bit 9) connects to nothing.
//
// The inline `ranges` netlist has `input [5:2] a` (Yosys `offset` 2, bits
// 2..5 least significant first) and `input [0:3] b` (`upto`, bits 6..9). By
// Yosys's `RTLIL::Wire::to_hdl_index` (index = offset + position, or for an
// up-to range offset + width - 1 - position): `a[2]` is bit 2, `a[5]` bit 5,
// `a[1]` is outside; `b[0]` is bit 9 and `b[3]` bit 6.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/services/links/netcrux_link.dart';
import 'package:netcrux/services/links/netcrux_link_placement.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

NetlistModel _counter() => NetlistModel.fromJson(
  jsonDecode(File('spec/fixtures/counter.json').readAsStringSync())
      as Map<String, Object?>,
);

NetlistModel _ranges() => NetlistModel.fromJson(const <String, Object?>{
  'modules': <String, Object?>{
    'top': <String, Object?>{
      'attributes': <String, Object?>{'top': '1'},
      'ports': <String, Object?>{
        'a': <String, Object?>{
          'direction': 'input',
          'bits': <int>[2, 3, 4, 5],
          'offset': 2,
        },
        'b': <String, Object?>{
          'direction': 'input',
          'bits': <int>[6, 7, 8, 9],
          'upto': 1,
        },
        'y': <String, Object?>{
          'direction': 'output',
          'bits': <int>[10, 11, 12, 13],
        },
        'z': <String, Object?>{
          'direction': 'output',
          'bits': <int>[14, 15, 16, 17],
        },
      },
      'cells': <String, Object?>{
        'u1': <String, Object?>{
          'type': r'$not',
          'port_directions': <String, Object?>{'A': 'input', 'Y': 'output'},
          'connections': <String, Object?>{
            'A': <int>[2, 3, 4, 5],
            'Y': <int>[10, 11, 12, 13],
          },
        },
        'u2': <String, Object?>{
          'type': r'$not',
          'port_directions': <String, Object?>{'A': 'input', 'Y': 'output'},
          'connections': <String, Object?>{
            'A': <int>[6, 7, 8, 9],
            'Y': <int>[14, 15, 16, 17],
          },
        },
      },
      'netnames': <String, Object?>{
        'a': <String, Object?>{
          'bits': <int>[2, 3, 4, 5],
          'offset': 2,
        },
        'b': <String, Object?>{
          'bits': <int>[6, 7, 8, 9],
          'upto': 1,
        },
        'y': <String, Object?>{
          'bits': <int>[10, 11, 12, 13],
        },
        'z': <String, Object?>{
          'bits': <int>[14, 15, 16, 17],
        },
      },
    },
  },
});

int _line = 0;

NetOverlayItem _item(
  NetOverlayKind kind,
  String path, {
  int? bit,
  int? color = 0xffff0000,
  double? width,
  NetOverlaySeverity? severity,
  String? message,
  bool fromTop = false,
  String? unreadable,
}) => NetOverlayItem(
  number: ++_line,
  line: _line,
  kind: kind,
  path: path,
  bit: bit,
  color: color,
  width: width,
  severity: severity,
  message: message,
  fromTop: fromTop,
  unreadable: unreadable,
);

/// The scope path and target of [placement], or the miss's reason.
Object _describe(NetlistModel model, NetOverlayPlacement placement) =>
    switch (placement) {
      NetOverlayMiss(:final reason) => 'miss: $reason',
      NetOverlayHit(:final scope, :final target) => (
        scope.path.join('.'),
        switch (target) {
          NetOverlayCellTarget(:final cellId) => 'cell $cellId',
          NetOverlayPinTarget(:final pinId) => 'pin $pinId',
          NetOverlayPortTarget(:final portId) => 'port $portId',
          NetOverlayNetTarget(:final netIds) =>
            'bits ${(netIds.toList()..sort()).join(',')}',
        },
      ),
    };

Object _place(NetlistModel model, NetOverlayItem item) =>
    _describe(model, resolveNetOverlayItem(model, item));

void main() {
  final counter = _counter();

  group('cells', () {
    test('rooted, from below the top, and inside an instance', () {
      expect(_place(counter, _item(.cell, 'top.q_reg')), ('', 'cell q_reg'));
      expect(_place(counter, _item(.cell, 'u_inc')), ('', 'cell u_inc'));
      expect(
        _place(counter, _item(.cell, r'top.u_inc.$add$inc.v:3$1')),
        ('u_inc', r'cell $add$inc.v:3$1'),
      );
      expect(
        _place(counter, _item(.cell, 'top.nope')),
        'miss: the design has no cell top.nope',
      );
    });

    test('agree with where a link places the same name', () {
      // The link reader (findNetCruxLinkElement) is the oracle: an overlay
      // cell reads its name by the link rule.
      for (final name in <String>[
        'top.q_reg',
        'q_reg',
        'top.u_inc',
        'u_inc',
        r'u_inc.$add$inc.v:3$1',
        'nope',
        'top.spare',
      ]) {
        final link = findNetCruxLinkElement(
          counter,
          NetCruxLinkElementKind.cell,
          name,
        );
        final placed = resolveNetOverlayItem(counter, _item(.cell, name));
        if (link == null) {
          expect(placed, isA<NetOverlayMiss>(), reason: name);
        } else {
          final hit = placed as NetOverlayHit;
          expect(hit.scope, link.scope, reason: name);
          expect(
            (hit.target as NetOverlayCellTarget).cellId,
            link.revealCell,
            reason: name,
          );
        }
      }
    });
  });

  group('nets and bits', () {
    test('a whole net, a select, a bit field, and their refusals', () {
      expect(_place(counter, _item(.net, 'top.n')), ('', 'bits 7,8'));
      expect(_place(counter, _item(.net, 'n')), ('', 'bits 7,8'));
      expect(_place(counter, _item(.net, 'top.n[1]')), ('', 'bits 8'));
      expect(_place(counter, _item(.net, 'top.n', bit: 0)), ('', 'bits 7'));
      expect(_place(counter, _item(.net, 'top.n[1:0]')), ('', 'bits 7,8'));
      expect(
        _place(counter, _item(.net, 'top.n[2]')),
        'miss: bit 2 is outside top.n[1:0]',
      );
      expect(
        _place(counter, _item(.net, 'top.n[1]', bit: 1)),
        'miss: the bit is named twice, in the path and in "bit"',
      );
      expect(
        _place(counter, _item(.net, 'top.spare')),
        'miss: no wire of top.spare is drawn on the schematic',
      );
      expect(
        _place(counter, _item(.net, 'top.nope')),
        'miss: the design has no net top.nope',
      );
    });

    test('the net a pin carries, when no net has the name', () {
      expect(_place(counter, _item(.net, 'top.q_reg.Q')), ('', 'bits 5,6'));
      expect(
        _place(counter, _item(.net, 'top.q_reg.Q', bit: 1)),
        ('', 'bits 6'),
      );
    });

    test('bits by the declared index, [5:2] and [0:3]', () {
      final ranges = _ranges();
      expect(_place(ranges, _item(.net, 'top.a', bit: 2)), ('', 'bits 2'));
      expect(_place(ranges, _item(.net, 'top.a[5]')), ('', 'bits 5'));
      expect(_place(ranges, _item(.net, 'top.a[4:3]')), ('', 'bits 3,4'));
      expect(
        _place(ranges, _item(.net, 'top.a', bit: 1)),
        'miss: bit 1 is outside top.a[5:2]',
      );
      expect(
        _place(ranges, _item(.net, 'top.a', bit: 6)),
        'miss: bit 6 is outside top.a[5:2]',
      );
      expect(_place(ranges, _item(.net, 'top.b', bit: 0)), ('', 'bits 9'));
      expect(_place(ranges, _item(.net, 'top.b[3]')), ('', 'bits 6'));
      expect(
        _place(ranges, _item(.net, 'top.b', bit: 4)),
        'miss: bit 4 is outside top.b[0:3]',
      );
      // A module port's bit follows the port's declared range too.
      expect(
        _place(ranges, _item(.pin, 'top.a', bit: 5)),
        ('', 'port port:a'),
      );
      expect(
        _place(ranges, _item(.pin, 'top.a', bit: 0)),
        'miss: bit 0 is outside the port top.a (4 bits)',
      );
    });
  });

  group('pins', () {
    test('a cell pin, a module port, and a bit outside the pin', () {
      expect(_place(counter, _item(.pin, 'top.q_reg.D')), ('', 'pin q_reg:D'));
      expect(_place(counter, _item(.pin, 'q_reg.D')), ('', 'pin q_reg:D'));
      expect(_place(counter, _item(.pin, 'top.clk')), ('', 'port port:clk'));
      expect(
        _place(counter, _item(.pin, 'top.q_reg.D', bit: 1)),
        ('', 'pin q_reg:D'),
      );
      expect(
        _place(counter, _item(.pin, 'top.q_reg.D', bit: 2)),
        'miss: bit 2 is outside the pin q_reg.D (2 bits)',
      );
      expect(
        _place(counter, _item(.pin, 'top.q_reg.NOPE')),
        'miss: the design has no drawn pin or port top.q_reg.NOPE',
      );
    });
  });

  group("the style file's targets, written from below the top", () {
    test('instance, term, net through a pin, top-level port, ids', () {
      expect(
        _place(counter, _item(.cell, 'u_inc', fromTop: true)),
        ('', 'cell u_inc'),
      );
      expect(
        _place(counter, _item(.pin, 'q_reg.D', fromTop: true)),
        ('', 'pin q_reg:D'),
      );
      expect(
        _place(counter, _item(.net, 'q_reg.Q', fromTop: true)),
        ('', 'bits 5,6'),
      );
      expect(
        _place(counter, _item(.pin, 'y', fromTop: true)),
        ('', 'port port:y'),
      );
      // Read only from below the top: `top.q_reg` is not `top.top.q_reg`.
      expect(
        _place(counter, _item(.cell, 'top.q_reg', fromTop: true)),
        isA<String>(),
      );
      expect(
        _place(
          counter,
          _item(.cell, '(instance ids)', fromTop: true, unreadable: 'by id'),
        ),
        'miss: by id',
      );
    });
  });

  group('merging and listing', () {
    test('later fields replace earlier, the badge takes the highest', () {
      final resolution = resolveNetOverlays(counter, <NetOverlaySource>[
        NetOverlaySource(
          path: '/r/a.json',
          document: NetOverlayDocument(
            source: 'lint',
            items: <NetOverlayItem>[
              _item(
                .cell,
                'top.q_reg',
                severity: .error,
                message: 'first',
              ),
              _item(.cell, 'nope'),
            ],
          ),
        ),
        NetOverlaySource(
          path: '/r/b.json',
          document: NetOverlayDocument(
            items: <NetOverlayItem>[
              _item(
                .cell,
                'q_reg',
                color: 0xff00ff00,
                width: 3,
                severity: .warning,
                message: 'second',
              ),
            ],
          ),
        ),
      ]);
      final top = HierarchyNode.rootOf(counter)!;
      final look = resolution.marksOf(top).cells['q_reg']!;
      expect(look.color, 0xff00ff00);
      expect(look.width, 3);
      expect(look.severity, NetOverlaySeverity.error);
      expect(look.notes.map((n) => (n.severity, n.message, n.source)), [
        (NetOverlaySeverity.error, 'first', 'lint'),
        (NetOverlaySeverity.warning, 'second', null),
      ]);
      expect(resolution.resolvedCount, 2);
      expect(resolution.unresolved.single.file, '/r/a.json');
      expect(
        resolution.unresolved.single.text,
        contains('the design has no cell nope'),
      );
    });
  });
}
