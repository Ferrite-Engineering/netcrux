// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';

/// Several traces at once (netcrux#107): adding keeps the traces on show,
/// each takes the lowest free palette slot, the same trace again replaces
/// itself in place, and remove, the narrower clears and clear take traces
/// away. Expected slots are worked out by hand from the rule "lowest slot no
/// trace on show holds".

TraceOverlay _members(
  Set<String> cells, {
  Set<String> edges = const <String>{},
  TraceOverlayMode mode = TraceOverlayMode.fanin,
}) => TraceOverlay(
  mode: mode,
  highlightedCellIds: cells,
  highlightedEdgeIds: edges,
  highlightedBoundaryPortIds: const <String>{},
);

const _a = SelectedElementCell(cellId: 'a');
const _b = SelectedElementCell(cellId: 'b');
const _c = SelectedElementCell(cellId: 'c');

void main() {
  late ProviderContainer container;
  late TraceOverlayNotifier notifier;
  TraceOverlay state() => container.read(traceOverlayProvider);

  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
    notifier = container.read(traceOverlayProvider.notifier);
  });

  void add(
    SelectedElement root,
    Set<String> cells, {
    TraceSource source = TraceSource.fanTrace,
    TraceOverlayMode mode = TraceOverlayMode.fanin,
    Set<String> edges = const <String>{},
  }) => notifier.add(
    root: root,
    rootLabel: (root as SelectedElementCell).cellId,
    source: source,
    members: _members(cells, edges: edges, mode: mode),
  );

  group('add', () {
    test('one trace is the overlay it drew, with one layer', () {
      add(_a, <String>{'a', 'x'}, edges: <String>{'e1'});
      expect(state().layers, hasLength(1));
      expect(state().hasSeveralTraces, isFalse);
      expect(state().highlightedCellIds, <String>{'a', 'x'});
      expect(state().highlightedEdgeIds, <String>{'e1'});
      expect(state().mode, TraceOverlayMode.fanin);
      expect(state().layers.single.colorSlot, 0);
      expect(state().layers.single.rootLabel, 'a');
    });

    test('a second trace keeps the first; the overlay is their union', () {
      add(_a, <String>{'a', 'x'}, edges: <String>{'e1'});
      add(
        _b,
        <String>{'b', 'x'},
        edges: <String>{'e1', 'e2'},
        mode: TraceOverlayMode.fanout,
      );
      expect(state().layers.map((l) => l.root), <SelectedElement>[_a, _b]);
      expect(state().hasSeveralTraces, isTrue);
      expect(state().highlightedCellIds, <String>{'a', 'b', 'x'});
      expect(state().highlightedEdgeIds, <String>{'e1', 'e2'});
      // The mode of the newest trace.
      expect(state().mode, TraceOverlayMode.fanout);
      expect(state().layersOfCell('x').map((l) => l.root), <Object>[_a, _b]);
      expect(state().layersOfEdge('e2').map((l) => l.root), <Object>[_b]);
    });

    test('the same root, command and direction replaces itself in place', () {
      add(_a, <String>{'a'});
      add(_b, <String>{'b'});
      add(_a, <String>{'a', 'y'});
      expect(state().layers.map((l) => l.root), <SelectedElement>[_a, _b]);
      expect(state().layers.first.colorSlot, 0);
      expect(state().layers.first.members.highlightedCellIds, <String>{
        'a',
        'y',
      });
    });

    test('another direction or command from the same root is a new trace', () {
      add(_a, <String>{'a'});
      add(_a, <String>{'a', 'z'}, mode: TraceOverlayMode.fanout);
      add(_a, <String>{'a', 'w'}, source: TraceSource.coneOfInfluence);
      expect(state().layers, hasLength(3));
      expect(state().layers.map((l) => l.colorSlot), <int>[0, 1, 2]);
    });

    test('empty members add nothing and leave the traces on show', () {
      add(_a, <String>{'a'});
      notifier.add(
        root: _b,
        rootLabel: 'b',
        source: TraceSource.fanTrace,
        members: TraceOverlay.empty,
      );
      expect(state().layers.map((l) => l.root), <SelectedElement>[_a]);
    });

    test('an overlay set whole is replaced by the first trace added', () {
      notifier.set(_members(<String>{'peer'}));
      expect(state().layers, isEmpty);
      add(_a, <String>{'a'});
      expect(state().layers.map((l) => l.root), <SelectedElement>[_a]);
      expect(state().highlightedCellIds, <String>{'a'});
    });
  });

  group('colour assignment order', () {
    test('new traces take slots 0, 1, 2 in the order they are added', () {
      add(_a, <String>{'a'});
      add(_b, <String>{'b'});
      add(_c, <String>{'c'});
      expect(state().layers.map((l) => l.colorSlot), <int>[0, 1, 2]);
    });

    test('a removed trace frees its slot for the next trace', () {
      add(_a, <String>{'a'});
      add(_b, <String>{'b'});
      add(_c, <String>{'c'});
      notifier.remove(1);
      add(const SelectedElementCell(cellId: 'd'), <String>{'d'});
      expect(state().layers.map((l) => l.colorSlot), <int>[0, 2, 1]);
    });

    test('the traces left keep their slots when one goes', () {
      add(_a, <String>{'a'});
      add(_b, <String>{'b'});
      add(_c, <String>{'c'});
      notifier.remove(0);
      expect(state().layers.map((l) => l.colorSlot), <int>[1, 2]);
    });

    test('nextTraceSlot is the lowest slot no trace holds', () {
      TraceLayer at(int slot) => TraceLayer(
        root: _a,
        rootLabel: 'a',
        source: TraceSource.fanTrace,
        mode: TraceOverlayMode.fanin,
        colorSlot: slot,
        members: TraceOverlay.empty,
      );
      expect(nextTraceSlot(const <TraceLayer>[]), 0);
      expect(nextTraceSlot(<TraceLayer>[at(0), at(1)]), 2);
      expect(nextTraceSlot(<TraceLayer>[at(1), at(2)]), 0);
      expect(nextTraceSlot(<TraceLayer>[at(0), at(2)]), 1);
    });
  });

  group('remove', () {
    test('removes the trace holding the slot and recomputes the union', () {
      add(_a, <String>{'a', 'x'});
      add(_b, <String>{'b', 'x'});
      notifier.remove(0);
      expect(state().layers.map((l) => l.root), <SelectedElement>[_b]);
      expect(state().highlightedCellIds, <String>{'b', 'x'});
    });

    test('removing the last trace leaves the empty overlay', () {
      add(_a, <String>{'a'});
      notifier.remove(0);
      expect(state(), TraceOverlay.empty);
      expect(state().isEmpty, isTrue);
    });

    test('a slot no trace holds changes nothing', () {
      add(_a, <String>{'a'});
      final before = state();
      notifier.remove(7);
      expect(identical(state(), before), isTrue);
    });
  });

  group('removeSource', () {
    test('Clear Cone of Influence takes the cones and leaves the rest', () {
      add(_a, <String>{'a'});
      add(_b, <String>{'b'}, source: TraceSource.coneOfInfluence);
      add(_c, <String>{'c'}, source: TraceSource.xTrace);
      notifier.removeSource(TraceSource.coneOfInfluence);
      expect(state().layers.map((l) => l.source), <TraceSource>[
        TraceSource.fanTrace,
        TraceSource.xTrace,
      ]);
      expect(state().hasSource(TraceSource.coneOfInfluence), isFalse);
      expect(state().hasSource(TraceSource.xTrace), isTrue);
    });

    test('an overlay set whole is cleared by any narrower clear', () {
      notifier.set(_members(<String>{'peer'}));
      expect(state().hasSource(TraceSource.xTrace), isTrue);
      notifier.removeSource(TraceSource.xTrace);
      expect(state().isEmpty, isTrue);
    });
  });

  group('clear', () {
    test('takes every trace away (Escape)', () {
      add(_a, <String>{'a'});
      add(_b, <String>{'b'}, source: TraceSource.coneOfInfluence);
      notifier.clear();
      expect(state(), TraceOverlay.empty);
      expect(state().layers, isEmpty);
    });
  });

  group('equality', () {
    test('the same union with other layers is a different overlay', () {
      final one = TraceOverlay.ofLayers(<TraceLayer>[
        TraceLayer(
          root: _a,
          rootLabel: 'a',
          source: TraceSource.fanTrace,
          mode: TraceOverlayMode.fanin,
          colorSlot: 0,
          members: _members(<String>{'a'}),
        ),
      ]);
      final flat = _members(<String>{'a'});
      expect(one == flat, isFalse);
      expect(one.highlightedCellIds, flat.highlightedCellIds);
    });
  });
}
