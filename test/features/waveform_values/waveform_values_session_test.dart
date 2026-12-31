// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// View > Show Values from WaveCrux, the requester half: which answers are
// drawn, when the values clear, and how the nets go out. The peer is a fake
// whose answers are written by hand from CXP §9.14 (value encoding CXP §9.14.1:
// `0f` is 8 bits 00001111 in hex), never computed by the code under test.

import 'dart:async';
import 'dart:ui' show Offset, Rect;

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart' show CruxCxpSignalValuesDelivery;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/schematic/schematic_value_label.dart';
import 'package:netcrux/features/waveform_values/waveform_cursors_provider.dart';
import 'package:netcrux/features/waveform_values/waveform_value_targets.dart';
import 'package:netcrux/features/waveform_values/waveform_values_session.dart';

/// A WaveCrux peer that answers each request with what the test queues, or
/// holds it until the test releases it.
class _FakePeer {
  final List<RequestSignalValues> asked = <RequestSignalValues>[];
  final List<Completer<CruxCxpSignalValuesDelivery>> _pending =
      <Completer<CruxCxpSignalValuesDelivery>>[];

  /// When true, each request waits for [release]; otherwise [answer] runs.
  bool hold = false;

  /// How many of the next calls the runtime's per-peer queue replaces with
  /// another tab's call: each returns `superseded` and is never sent.
  int supersede = 0;

  /// Answers a request: honoured, at [time], with one value per element.
  RequestSignalValuesAck Function(RequestSignalValues request) answer = (r) =>
      RequestSignalValuesAck.declined(
        inReplyTo: 'x',
        reason: 'unsupported',
      );

  Future<CruxCxpSignalValuesDelivery> send(
    String peerId,
    RequestSignalValues request,
  ) {
    asked.add(request);
    if (supersede > 0) {
      supersede--;
      return Future.syncValue((
        delivered: false,
        ack: null,
        error: null,
        superseded: true,
      ));
    }
    if (!hold) return Future.syncValue(delivered(answer(request)));
    final c = Completer<CruxCxpSignalValuesDelivery>();
    _pending.add(c);
    return c.future;
  }

  /// Answers the [index]th held request with [ack].
  void release(int index, RequestSignalValuesAck ack) =>
      _pending[index].complete(delivered(ack));

  /// Replaces the [index]th held request, as the runtime does when a newer
  /// call to the same peer arrives while it waits.
  void replace(int index) => _pending[index].complete((
    delivered: false,
    ack: null,
    error: null,
    superseded: true,
  ));

  static CruxCxpSignalValuesDelivery delivered(RequestSignalValuesAck? ack) =>
      (delivered: true, ack: ack, error: null, superseded: false);
}

/// An honoured answer at [time] giving each requested path the value
/// [valueOf] names: a `known`/`x` value as (bits, radix), or a bare state.
RequestSignalValuesAck _ack(
  RequestSignalValues request,
  String time,
  Object Function(String path) valueOf, {
  String root = 'tb.uut',
}) => RequestSignalValuesAck(
  inReplyTo: 'm',
  honored: true,
  time: CxpTime.parse(time),
  root: root,
  values: <CxpSignalValue>[
    for (final e in request.elements)
      switch (valueOf(e.path)) {
        (final String bits, final String radix) => CxpSignalValue.fromBits(
          path: e.path,
          bits: bits,
          radix: radix,
        ),
        final String state => CxpSignalValue.unread(path: e.path, state: state),
        _ => throw StateError('bad test value'),
      },
  ],
);

WaveformCursor _cursor(
  String time, {
  String peer = 'wavecrux-1',
  int seq = 1,
}) => WaveformCursor(
  peerId: peer,
  time: CxpTime.parse(time),
  designId: 'd1',
  traceId: 'tab-1',
  sequence: seq,
);

const List<WaveformValueTarget> _targets = <WaveformValueTarget>[
  WaveformValueTarget(netName: 'a', path: 'top.a', anchor: Offset(10, 20)),
  WaveformValueTarget(netName: 'bus', path: 'top.bus', anchor: Offset(30, 40)),
];

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

typedef _Acceptor =
    bool Function({
      required int answerRound,
      required int latestRound,
      required CxpTime? roundTime,
      required CxpTime? answerTime,
    });

/// The oracle for [WaveformValuesSession.acceptsAnswer], derived from the
/// rule (CXP §9.13: only the latest instant; CXP §9.14: the answer's time):
/// the names of the cases [accepts] gets wrong.
List<String> _oracleFailures(_Acceptor accepts) {
  final t1 = CxpTime.parse('100ps');
  final t2 = CxpTime.parse('200ps');
  final cases = <(String, bool, bool)>[
    (
      'the latest round, first answer',
      accepts(answerRound: 3, latestRound: 3, roundTime: null, answerTime: t1),
      true,
    ),
    (
      'the latest round, same instant as its first answer',
      accepts(answerRound: 3, latestRound: 3, roundTime: t1, answerTime: t1),
      true,
    ),
    (
      'an earlier round, even at the same instant',
      accepts(answerRound: 2, latestRound: 3, roundTime: null, answerTime: t1),
      false,
    ),
    (
      'an earlier round after the latest one answered',
      accepts(answerRound: 2, latestRound: 3, roundTime: t2, answerTime: t2),
      false,
    ),
    (
      'the latest round naming another instant than its first answer',
      accepts(answerRound: 3, latestRound: 3, roundTime: t1, answerTime: t2),
      false,
    ),
    (
      'a decline in the latest round (it clears the values)',
      accepts(answerRound: 3, latestRound: 3, roundTime: t1, answerTime: null),
      true,
    ),
    (
      'a decline of an earlier round (it must not clear newer values)',
      accepts(answerRound: 2, latestRound: 3, roundTime: t1, answerTime: null),
      false,
    ),
  ];
  return <String>[
    for (final (name, got, want) in cases)
      if (got != want) name,
  ];
}

void main() {
  group('acceptsAnswer (the stale-answer decision)', () {
    test('takes only the latest round, at one instant', () {
      expect(_oracleFailures(WaveformValuesSession.acceptsAnswer), isEmpty);
    });

    // Rule 8: each deliberately broken variant must fail the oracle.
    test('a variant that ignores the round fails the oracle', () {
      bool ignoresRound({
        required int answerRound,
        required int latestRound,
        required CxpTime? roundTime,
        required CxpTime? answerTime,
      }) => roundTime == null || answerTime == null || roundTime == answerTime;
      expect(_oracleFailures(ignoresRound), isNotEmpty);
    });

    test('a variant that ignores the instant fails the oracle', () {
      bool ignoresTime({
        required int answerRound,
        required int latestRound,
        required CxpTime? roundTime,
        required CxpTime? answerTime,
      }) => answerRound == latestRound;
      expect(_oracleFailures(ignoresTime), isNotEmpty);
    });

    test('a variant that takes newer rounds too fails the oracle', () {
      bool atLeast({
        required int answerRound,
        required int latestRound,
        required CxpTime? roundTime,
        required CxpTime? answerTime,
      }) => answerRound >= latestRound - 1;
      expect(_oracleFailures(atLeast), isNotEmpty);
    });
  });

  group('WaveformValuesSession', () {
    late _FakePeer peer;
    late WaveformValuesSession session;
    late List<WaveformValuesState> seen;
    final key = Object();

    setUp(() {
      peer = _FakePeer();
      session = WaveformValuesSession(send: peer.send, debounce: Duration.zero)
        ..onChanged = (s) => (seen..add(s));
      seen = <WaveformValuesState>[];
    });

    tearDown(() => session.dispose());

    void at(WaveformCursor? cursor, {bool enabled = true, Object? drawing}) =>
        session.update(
          enabled: enabled,
          cursor: cursor,
          targets: _targets,
          targetsKey: drawing ?? key,
        );

    test("draws the fake peer's hand-written values with the answer's time, "
        'and the request names the trace, the design and every net', () async {
      peer.answer = (r) => _ack(
        r,
        '41250ps',
        (p) =>
            p == 'top.a' ? ('1', CxpSignalRadix.binary) : ('00001111', 'hex'),
      );
      at(_cursor('41249ps'));
      await _settle();

      final request = peer.asked.single;
      expect(request.time, CxpTime.parse('41249ps'));
      expect(request.traceId, 'tab-1');
      expect(request.designId, 'd1');
      expect(request.root, isNull, reason: 'the first request lets it infer');
      expect(request.elements.map((e) => e.kind).toSet(), {ElementKind.net});
      expect(request.elements.map((e) => e.path), ['top.a', 'top.bus']);

      expect(session.state.status, WaveformValuesStatus.shown);
      expect(
        session.state.time,
        CxpTime.parse('41250ps'),
        reason: "CXP §9.14: the answer's time, not the time asked",
      );
      expect(session.state.labels, const <SchematicValueLabel>[
        SchematicValueLabel(x: 10, y: 20, text: '1'),
        SchematicValueLabel(x: 30, y: 40, text: "'h0f"),
      ]);
    });

    test('the root the peer answered with goes on the next request', () async {
      peer.answer = (r) => _ack(r, '1ns', (_) => ('0', 'binary'));
      at(_cursor('1ns'));
      await _settle();
      at(_cursor('2ns', seq: 2));
      await _settle();
      expect(peer.asked, hasLength(2));
      expect(peer.asked.last.root, 'tb.uut');
    });

    test('an answer older than the latest request is dropped (by sequence), '
        'and the newer one drawn', () async {
      peer.hold = true;
      at(_cursor('100ps'));
      await _settle();
      expect(peer.asked, hasLength(1));
      // The cursor moves on while the first request is out; the runtime
      // would hold the second behind the first, the fake does not.
      at(_cursor('200ps', seq: 2));
      await _settle();
      expect(peer.asked, hasLength(2));

      // The first request's answer arrives while the newer one is still out:
      // it is not drawn, though nothing newer is there yet.
      peer.release(0, _ack(peer.asked[0], '100ps', (_) => ('0', 'binary')));
      await _settle();
      expect(session.state.status, WaveformValuesStatus.waiting);
      expect(session.state.labels, isEmpty);

      peer.release(1, _ack(peer.asked[1], '200ps', (_) => ('1', 'binary')));
      await _settle();
      expect(session.state.time, CxpTime.parse('200ps'));
      expect(session.state.labels.map((l) => l.text), ['1', '1']);
    });

    test('an older answer arriving after the newer one does not replace '
        'it', () async {
      peer.hold = true;
      at(_cursor('100ps'));
      await _settle();
      at(_cursor('200ps', seq: 2));
      await _settle();
      peer.release(1, _ack(peer.asked[1], '200ps', (_) => ('1', 'binary')));
      await _settle();
      peer.release(0, _ack(peer.asked[0], '100ps', (_) => ('0', 'binary')));
      await _settle();
      expect(session.state.time, CxpTime.parse('200ps'));
      expect(session.state.labels.map((l) => l.text), ['1', '1']);
    });

    test("a call another tab's call replaced is asked again, and its answer "
        'drawn', () async {
      // Two tabs of one folder follow the same peer; the runtime keeps one
      // waiting call per peer, so the other tab's call replaces this one.
      peer.answer = (r) => _ack(r, '100ps', (_) => ('0', 'binary'));
      at(_cursor('100ps'));
      await _settle();
      expect(session.state.time, CxpTime.parse('100ps'));

      peer
        ..supersede = 1
        ..answer = ((r) => _ack(r, '200ps', (_) => ('1', 'binary')));
      at(_cursor('200ps', seq: 2));
      await _settle();
      expect(
        peer.asked,
        hasLength(3),
        reason: 'the replaced call for 200ps is asked again',
      );
      expect(peer.asked.last.time, CxpTime.parse('200ps'));
      expect(session.state.status, WaveformValuesStatus.shown);
      expect(
        session.state.time,
        CxpTime.parse('200ps'),
        reason: 'never left resting on the older instant',
      );
      expect(session.state.labels.map((l) => l.text), ['1', '1']);
    });

    test('a call replaced by a newer round of the same tab is not asked '
        'again', () async {
      peer.hold = true;
      at(_cursor('100ps'));
      await _settle();
      at(_cursor('150ps', seq: 2));
      await _settle();
      at(_cursor('200ps', seq: 3));
      await _settle();
      // The runtime replaces the waiting 150ps call with the 200ps one.
      peer.replace(1);
      await _settle();
      expect(
        peer.asked,
        hasLength(3),
        reason: 'the newer round asks by itself; asking again would drop it',
      );
      peer.release(2, _ack(peer.asked[2], '200ps', (_) => ('1', 'binary')));
      await _settle();
      expect(session.state.time, CxpTime.parse('200ps'));
    });

    test('a decline of an older request does not clear newer values', () async {
      peer.hold = true;
      at(_cursor('100ps'));
      await _settle();
      at(_cursor('200ps', seq: 2));
      await _settle();
      peer.release(1, _ack(peer.asked[1], '200ps', (_) => ('1', 'binary')));
      await _settle();
      peer.release(
        0,
        RequestSignalValuesAck.declined(inReplyTo: 'm', reason: 'busy'),
      );
      await _settle();
      expect(session.state.status, WaveformValuesStatus.shown);
      expect(session.state.time, CxpTime.parse('200ps'));
    });

    test('within one round, a batch naming another instant is dropped '
        '(by time)', () async {
      final batched = WaveformValuesSession(
        send: peer.send,
        debounce: Duration.zero,
        batchSize: 1,
      );
      addTearDown(batched.dispose);
      var n = 0;
      peer.answer = (r) => _ack(
        r,
        n++ == 0 ? '100ps' : '101ps',
        (_) => ('1', 'binary'),
      );
      batched.update(
        enabled: true,
        cursor: _cursor('100ps'),
        targets: _targets,
        targetsKey: key,
      );
      await _settle();
      expect(peer.asked, hasLength(2));
      expect(batched.state.time, CxpTime.parse('100ps'));
      expect(
        batched.state.labels.map((l) => l.text),
        ['1'],
        reason: 'the second net was answered for another instant',
      );
    });

    test('the peer going away clears the values at once', () async {
      peer.answer = (r) => _ack(r, '5ns', (_) => ('1', 'binary'));
      at(_cursor('5ns'));
      await _settle();
      expect(session.state.labels, isNotEmpty);

      at(null);
      expect(session.state.status, WaveformValuesStatus.waiting);
      expect(session.state.labels, isEmpty);
      expect(seen.last.labels, isEmpty, reason: 'told at once, no timer');
    });

    test('an answer still out when the peer leaves is never drawn', () async {
      peer.hold = true;
      at(_cursor('5ns'));
      await _settle();
      at(null);
      peer.release(0, _ack(peer.asked[0], '5ns', (_) => ('1', 'binary')));
      await _settle();
      expect(session.state.status, WaveformValuesStatus.waiting);
      expect(session.state.labels, isEmpty);
    });

    test('unknown_path, ambiguous_path, unavailable and an unknown state '
        'draw no value', () async {
      peer.answer = (r) => _ack(
        r,
        '5ns',
        (p) => p == 'top.a' ? CxpSignalState.unknownPath : 'future_state',
      );
      at(_cursor('5ns'));
      await _settle();
      expect(session.state.status, WaveformValuesStatus.shown);
      expect(session.state.labels, isEmpty);

      peer.answer = (r) => _ack(
        r,
        '6ns',
        (p) => p == 'top.a'
            ? CxpSignalState.ambiguousPath
            : CxpSignalState.unavailable,
      );
      at(_cursor('6ns', seq: 2));
      await _settle();
      expect(session.state.labels, isEmpty);
    });

    test('x and z are values, and are drawn', () async {
      peer.answer = (r) => _ack(
        r,
        '5ns',
        (p) => p == 'top.a' ? ('z', 'binary') : ('0000xxxx', 'hex'),
      );
      at(_cursor('5ns'));
      await _settle();
      expect(session.state.labels.map((l) => l.text), ['z', "'h0x"]);
    });

    test('a declined request clears what was drawn', () async {
      peer.answer = (r) => _ack(r, '5ns', (_) => ('1', 'binary'));
      at(_cursor('5ns'));
      await _settle();
      peer.answer = (r) =>
          RequestSignalValuesAck.declined(inReplyTo: 'm', reason: 'no trace');
      at(_cursor('6ns', seq: 2));
      await _settle();
      expect(session.state.status, WaveformValuesStatus.waiting);
      expect(session.state.labels, isEmpty);
    });

    test('turning it off clears and stops asking', () async {
      peer.answer = (r) => _ack(r, '5ns', (_) => ('1', 'binary'));
      at(_cursor('5ns'));
      await _settle();
      at(_cursor('6ns', seq: 2), enabled: false);
      await _settle();
      expect(session.state, WaveformValuesState.off);
      expect(peer.asked, hasLength(1));
    });

    test('another drawing clears the old labels before asking again', () async {
      peer.answer = (r) => _ack(r, '5ns', (_) => ('1', 'binary'));
      at(_cursor('5ns'));
      await _settle();
      peer.hold = true;
      at(_cursor('5ns'), drawing: Object());
      expect(session.state.labels, isEmpty);
      await _settle();
      expect(peer.asked, hasLength(2));
    });

    test('nets go out in bounded batches, the ones on screen first', () async {
      final many = <WaveformValueTarget>[
        for (var i = 0; i < 300; i++)
          WaveformValueTarget(
            netName: 'n$i',
            path: 'top.n$i',
            anchor: Offset(i.toDouble(), 0),
          ),
      ];
      peer.answer = (r) => _ack(r, '5ns', (_) => ('1', 'binary'));
      session.update(
        enabled: true,
        cursor: _cursor('5ns'),
        targets: many,
        targetsKey: key,
        visible: () => const Rect.fromLTRB(290, -1, 400, 1),
      );
      await _settle();
      expect(peer.asked.map((r) => r.elements.length), [256, 44]);
      expect(
        peer.asked.first.elements.take(10).map((e) => e.path),
        [for (var i = 290; i < 300; i++) 'top.n$i'],
      );
      expect(peer.asked.last.root, 'tb.uut');
      expect(session.state.labels, hasLength(300));
    });
  });

  group('waveformValueText', () {
    CxpSignalValue v(String bits, String radix) =>
        CxpSignalValue.fromBits(path: 'p', bits: bits, radix: radix);

    test('a bit as it is; a bus in its radix, marked as Verilog does', () {
      expect(waveformValueText(v('1', 'hex')), '1');
      expect(waveformValueText(v('x', 'binary')), 'x');
      expect(waveformValueText(v('0101', 'binary')), "'b0101");
      expect(waveformValueText(v('001111', 'octal')), "'o17");
      expect(waveformValueText(v('11111111', 'unsigned')), '255');
      expect(waveformValueText(v('11111111', 'signed')), '-1');
    });

    test('a radix this build does not know is shown as sent', () {
      final value = CxpSignalValue.read(
        path: 'p',
        state: CxpSignalState.known,
        value: 'A',
        radix: 'ascii',
        width: 8,
      );
      expect(waveformValueText(value), 'A');
    });
  });

  group('waveformCursorFor', () {
    WaveformCursor c(String peer, String? design, int seq) => WaveformCursor(
      peerId: peer,
      time: CxpTime.parse('1ns'),
      designId: design,
      sequence: seq,
    );

    test('the most recent cursor on this design; none without a design', () {
      final cursors = {
        'w1': c('w1', 'd1', 1),
        'w2': c('w2', 'd1', 3),
        'w3': c('w3', 'd2', 4),
        'w4': c('w4', null, 5),
      };
      expect(waveformCursorFor(cursors, 'd1')?.peerId, 'w2');
      expect(waveformCursorFor(cursors, 'd9'), isNull);
      expect(waveformCursorFor(cursors, null), isNull);
    });
  });
}
