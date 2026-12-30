// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The overlay files' marks on the canvas: a marked cell is outlined 4 units
// outside its body and tinted by its fill, a module port outlined, a pin a
// dot; a trace that dims an element draws its mark faint; and with no marks
// the canvas paints exactly as before. Geometry from `badgeGraph`: `u_and`
// at (20, 30) 80 x 60 with pin `u_and:Y` at (76, 28) 4 x 4 inside it,
// `port:y` at (160, 30) 16 x 16.

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/rendering/schematic_painter.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

import 'annotation_badge_layout_test.dart' show badgeGraph;

final ThemeData _theme = ThemeData.light();

List<RecordedInvocation> _paint(
  LaidOutGraph graph,
  NetOverlayScopeMarks? marks, {
  TraceOverlay overlay = TraceOverlay.empty,
}) {
  final renderObject = SchematicCanvasRenderObject(
    laidOut: graph,
    transform: ViewportTransform.identity,
    theme: _theme,
    statsSink: const NoopRenderStatsSink(),
    overlay: overlay,
    overlayMarks: marks,
  )..layout(BoxConstraints.tight(const Size(800, 800)));
  final context = TestRecordingPaintingContext(TestRecordingCanvas());
  renderObject.paint(context, Offset.zero);
  return (context.canvas as TestRecordingCanvas).invocations;
}

/// The (rect, paint) of every drawRect in [rgb] (alpha ignored).
List<(Rect, Paint)> _rects(List<RecordedInvocation> calls, int rgb) => [
  for (final call in calls)
    if (call.invocation.memberName == #drawRect &&
        ((call.invocation.positionalArguments[1] as Paint).color.toARGB32() &
                0xFFFFFF) ==
            rgb)
      (
        call.invocation.positionalArguments[0] as Rect,
        call.invocation.positionalArguments[1] as Paint,
      ),
];

String _describe(List<RecordedInvocation> calls) => <String>[
  for (final call in calls)
    '${call.invocation.memberName} ${call.invocation.positionalArguments}',
].join('\n');

void main() {
  test('a cell is outlined outside its body and tinted by its fill', () {
    final calls = _paint(
      badgeGraph(),
      const NetOverlayScopeMarks(
        cells: <String, NetOverlayLook>{
          'u_and': NetOverlayLook(
            color: 0xffd62728,
            width: 3,
            fill: 0x40123456,
          ),
        },
      ),
    );
    const body = Rect.fromLTRB(16, 26, 104, 94);
    final red = _rects(calls, 0xd62728);
    expect(red.map((r) => r.$1), <Rect>[body]);
    expect(red.single.$2.style, PaintingStyle.stroke);
    expect(red.single.$2.strokeWidth, 3);
    final tint = _rects(calls, 0x123456);
    expect(tint.map((r) => r.$1), <Rect>[body]);
    expect(tint.single.$2.color.a, closeTo(0x40 / 255, 0.01));
  });

  test('a severity alone outlines in its colour and badges the corner', () {
    final calls = _paint(
      badgeGraph(),
      const NetOverlayScopeMarks(
        ports: <String, NetOverlayLook>{
          'port:y': NetOverlayLook(severity: NetOverlaySeverity.warning),
        },
      ),
    );
    expect(_rects(calls, 0xff7f0e).map((r) => r.$1), <Rect>[
      const Rect.fromLTRB(156, 26, 180, 50),
    ]);
    final badges = [
      for (final call in calls)
        if (call.invocation.memberName == #drawCircle &&
            call.invocation.positionalArguments[0] == const Offset(180, 26))
          call,
    ];
    expect(badges, isNotEmpty);
  });

  test('a pin is a dot at its centre', () {
    final calls = _paint(
      badgeGraph(),
      const NetOverlayScopeMarks(
        pins: <String, NetOverlayLook>{
          'u_and:Y': NetOverlayLook(color: 0xff00aa00),
        },
      ),
    );
    final dots = [
      for (final call in calls)
        if (call.invocation.memberName == #drawCircle &&
            ((call.invocation.positionalArguments[2] as Paint).color
                        .toARGB32() &
                    0xFFFFFF) ==
                0x00aa00)
          call.invocation.positionalArguments[0] as Offset,
    ];
    expect(dots, <Offset>[const Offset(98, 60)]);
  });

  test('a trace that dims the cell draws its mark faint', () {
    const marks = NetOverlayScopeMarks(
      cells: <String, NetOverlayLook>{
        'u_and': NetOverlayLook(color: 0xffd62728),
      },
    );
    final dimmed = _paint(
      badgeGraph(),
      marks,
      overlay: const TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: <String>{'u_or'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{},
      ),
    );
    expect(_rects(dimmed, 0xd62728).single.$2.color.a, closeTo(0.35, 0.01));
    final lit = _paint(
      badgeGraph(),
      marks,
      overlay: const TraceOverlay(
        mode: TraceOverlayMode.fanin,
        highlightedCellIds: <String>{'u_and'},
        highlightedEdgeIds: <String>{},
        highlightedBoundaryPortIds: <String>{},
      ),
    );
    expect(_rects(lit, 0xd62728).single.$2.color.a, 1);
  });

  test('with no marks the canvas paints exactly as without the seam', () {
    final without = _describe(_paint(badgeGraph(), null));
    expect(
      _describe(_paint(badgeGraph(), NetOverlayScopeMarks.empty)),
      without,
    );
    expect(
      _describe(
        _paint(
          badgeGraph(),
          const NetOverlayScopeMarks(
            cells: <String, NetOverlayLook>{
              'u_elsewhere': NetOverlayLook(color: 0xffd62728),
            },
          ),
        ),
      ),
      without,
    );
  });
}
