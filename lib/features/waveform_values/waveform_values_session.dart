// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:ui' show Rect;

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart' show CruxCxpSignalValuesDelivery;
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/schematic/schematic_value_label.dart';
import 'package:netcrux/features/waveform_values/waveform_cursors_provider.dart';
import 'package:netcrux/features/waveform_values/waveform_value_targets.dart';

/// Sends one `request_signal_values` to a peer and waits for its answer:
/// `CruxCxpRuntime.requestSignalValues` in the app.
typedef WaveformValuesSender =
    Future<CruxCxpSignalValuesDelivery> Function(
      String peerId,
      RequestSignalValues request,
    );

/// What a tab shows of View > Show Values from WaveCrux.
enum WaveformValuesStatus {
  /// The toggle is off: nothing is asked and nothing drawn.
  off,

  /// The toggle is on and nothing is drawn: no WaveCrux cursor on this
  /// design, no answer yet, or the last request was declined.
  waiting,

  /// Values are drawn, for [WaveformValuesState.time].
  shown,
}

/// The values a tab draws and the instant they are for.
@immutable
class WaveformValuesState {
  const WaveformValuesState._(this.status, this.time, this.labels);

  /// Values for [time], drawn as [labels].
  factory WaveformValuesState.shown(
    CxpTime time,
    List<SchematicValueLabel> labels,
  ) => WaveformValuesState._(
    WaveformValuesStatus.shown,
    time,
    List<SchematicValueLabel>.unmodifiable(labels),
  );

  /// The toggle is off.
  static const WaveformValuesState off = WaveformValuesState._(
    WaveformValuesStatus.off,
    null,
    <SchematicValueLabel>[],
  );

  /// The toggle is on and nothing is drawn.
  static const WaveformValuesState waiting = WaveformValuesState._(
    WaveformValuesStatus.waiting,
    null,
    <SchematicValueLabel>[],
  );

  /// What is shown.
  final WaveformValuesStatus status;

  /// The instant the values are for, as the peer's answer named it
  /// (CXP §9.14: never the time asked for); set only when [status] is shown.
  final CxpTime? time;

  /// One label per net with a value.
  final List<SchematicValueLabel> labels;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WaveformValuesState &&
          other.status == status &&
          other.time == time &&
          _sameLabels(other.labels, labels));

  @override
  int get hashCode => Object.hash(status, time, Object.hashAll(labels));

  static bool _sameLabels(
    List<SchematicValueLabel> a,
    List<SchematicValueLabel> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Asks the WaveCrux peer whose cursor a tab follows for the values of the
/// nets the tab draws, and keeps the tab's [WaveformValuesState].
///
/// * **Debounced.** A cursor move schedules a request after [debounce]; a
///   drag asks once, where it comes to rest.
/// * **Batched.** The nets go out in requests of at most
///   [kCxpSignalValuesMaxElements], the ones on screen first, one at a time
///   (CXP §9.13). The first request names every net on screen, so the peer
///   infers its root from all of them; later ones send the root it answered.
///   A call another tab's call replaced in the runtime's per-peer queue
///   (`superseded`) is asked again after [debounce], so a tab never rests
///   on an older instant than the cursor's.
/// * **Never stale.** Every round of requests has a sequence number, and an
///   answer is taken only when it belongs to the latest round and, after the
///   round's first answer, names the same instant ([acceptsAnswer]). The
///   values clear at once when the toggle goes off, the peer's cursor goes
///   (it said so, or the peer left), another peer's cursor is followed, the
///   drawn nets change, or a request is declined or fails.
/// * **Only values.** A net whose state is `unknown_path`,
///   `ambiguous_path`, `unavailable` or one this build does not know draws
///   nothing.
class WaveformValuesSession {
  /// Creates a session that asks through [send].
  WaveformValuesSession({
    required this._send,
    this.debounce = const Duration(milliseconds: 120),
    this.batchSize = kCxpSignalValuesMaxElements,
  }) : assert(
         batchSize > 0 && batchSize <= kCxpSignalValuesMaxElements,
         'a request names 1 to $kCxpSignalValuesMaxElements elements',
       );

  final WaveformValuesSender _send;

  /// How long the cursor has to rest before its values are asked for.
  final Duration debounce;

  /// The most nets one request names.
  final int batchSize;

  /// Told of every change of [state].
  void Function(WaveformValuesState state)? onChanged;

  /// What the tab shows now.
  WaveformValuesState get state => _state;
  WaveformValuesState _state = WaveformValuesState.off;

  bool _enabled = false;
  WaveformCursor? _cursor;
  List<WaveformValueTarget> _targets = const <WaveformValueTarget>[];
  Object? _targetsKey;
  Rect? Function() _visible = _noVisibleRect;

  Timer? _timer;

  /// The sequence number of the latest round of requests.
  int _round = 0;

  /// The instant the latest round's first accepted answer named.
  CxpTime? _roundTime;

  /// The values of the latest round, by net name.
  final Map<String, CxpSignalValue> _values = <String, CxpSignalValue>{};

  /// The root each trace answered with, by peer and trace.
  final Map<String, String> _roots = <String, String>{};

  bool _disposed = false;

  static Rect? _noVisibleRect() => null;

  /// Brings the session up to date.
  ///
  /// [targets] are the nets the tab draws now and [targetsKey] says which
  /// layout they came from: a different key is a different drawing, whose
  /// old labels would sit in the wrong places, so they clear at once.
  /// [visible] gives the part of the layout on screen when a request goes
  /// out.
  void update({
    required bool enabled,
    required WaveformCursor? cursor,
    required List<WaveformValueTarget> targets,
    required Object? targetsKey,
    Rect? Function()? visible,
  }) {
    if (_disposed) return;
    _visible = visible ?? _noVisibleRect;
    if (!enabled) {
      _enabled = false;
      _cursor = null;
      _drop(WaveformValuesState.off);
      return;
    }
    final drawingChanged = !identical(targetsKey, _targetsKey);
    final peerChanged = cursor?.peerId != _cursor?.peerId;
    final traceChanged = cursor?.traceId != _cursor?.traceId;
    final wasEnabled = _enabled;
    _enabled = true;
    _targets = targets;
    _targetsKey = targetsKey;
    final previous = _cursor;
    _cursor = cursor;
    if (cursor != null && !peerChanged) {
      _roots.removeWhere((key, _) => !key.startsWith('${cursor.peerId}\u0000'));
    } else {
      _roots.clear();
    }
    if (cursor == null || targets.isEmpty) {
      _drop(WaveformValuesState.waiting);
      return;
    }
    if (!wasEnabled || drawingChanged || peerChanged || traceChanged) {
      _drop(WaveformValuesState.waiting);
      _schedule();
      return;
    }
    if (previous == null || previous.time != cursor.time) _schedule();
  }

  /// Stops asking; no further [onChanged] calls.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _round++;
    onChanged = null;
  }

  /// Whether an answer of round [answerRound] is acted on, when the latest
  /// round is [latestRound] and its first accepted answer named [roundTime]
  /// (null before one did). [answerTime] is the instant the answer names, or
  /// null when it read nothing (declined, refused, timed out), which clears
  /// the values when it is acted on.
  ///
  /// An answer of an earlier round is dropped, whatever it says: a newer
  /// request is out, or the values were cleared since. Within a round every
  /// answer with values must name the instant its first did, so values of
  /// two instants are never drawn together.
  @visibleForTesting
  static bool acceptsAnswer({
    required int answerRound,
    required int latestRound,
    required CxpTime? roundTime,
    required CxpTime? answerTime,
  }) =>
      answerRound == latestRound &&
      (roundTime == null || answerTime == null || roundTime == answerTime);

  /// Clears every value and stops any round in flight, showing [next].
  void _drop(WaveformValuesState next) {
    _timer?.cancel();
    _timer = null;
    _round++;
    _roundTime = null;
    _values.clear();
    _publish(next);
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(debounce, () {
      _timer = null;
      unawaited(_ask());
    });
  }

  Future<void> _ask() async {
    final cursor = _cursor;
    if (_disposed || !_enabled || cursor == null || _targets.isEmpty) return;
    final round = ++_round;
    _roundTime = null;
    final ordered = visibleTargetsFirst(_targets, _visible());
    var first = true;
    for (var start = 0; start < ordered.length; start += batchSize) {
      if (round != _round) return;
      final end = start + batchSize < ordered.length
          ? start + batchSize
          : ordered.length;
      final batch = ordered.sublist(start, end);
      final rootKey = '${cursor.peerId}\u0000${cursor.traceId ?? ''}';
      // Within every bound of CXP §9.13: 1 to [batchSize] paths, each no
      // longer than the bound (waveformValueTargets), a trace id the peer's
      // own decoded notify_cursor held to its bound, and a root kept only
      // when it fits ([_keepRoot]).
      final request = RequestSignalValues(
        time: cursor.time,
        elements: <ElementId>[
          for (final target in batch)
            ElementId(kind: ElementKind.net, path: target.path),
        ],
        designId: cursor.designId,
        traceId: cursor.traceId,
        root: _roots[rootKey],
        radixHint: CxpSignalRadix.hex,
      );
      CruxCxpSignalValuesDelivery delivery;
      try {
        delivery = await _send(cursor.peerId, request);
      } on Object {
        if (round == _round) _drop(WaveformValuesState.waiting);
        return;
      }
      if (_disposed) return;
      if (delivery.superseded) {
        // The runtime keeps one waiting call per peer for the whole app, so
        // another tab following the same peer can replace the call. Nothing
        // else would ask for the cursor's instant again until it moves, so
        // the latest round asks again after the debounce. A newer round of
        // the session (round != _round), or one already scheduled, asks by
        // itself.
        if (round == _round && _timer == null) _schedule();
        return;
      }
      final ack = delivery.ack;
      final time = ack != null && ack.honored ? ack.time : null;
      if (!acceptsAnswer(
        answerRound: round,
        latestRound: _round,
        roundTime: _roundTime,
        answerTime: time,
      )) {
        return;
      }
      if (ack == null || time == null) {
        // Declined, refused, timed out or unreachable: what was drawn is no
        // longer known to be what the trace holds.
        _drop(WaveformValuesState.waiting);
        return;
      }
      _roundTime = time;
      _keepRoot(rootKey, ack.root);
      if (first) {
        _values.clear();
        first = false;
      }
      for (var i = 0; i < batch.length && i < ack.values.length; i++) {
        final value = ack.values[i];
        if (_drawsValue(value)) _values[batch[i].netName] = value;
      }
      _publish(WaveformValuesState.shown(time, _labels()));
    }
  }

  /// Remembers the root a trace answered with, to send on later requests to
  /// it (CXP §9.13.2), when a request may carry it.
  void _keepRoot(String key, String? root) {
    if (root == null || root.length > kCxpSignalRootMaxLength) return;
    _roots[key] = root;
  }

  /// Whether [value] is drawn: a value read, in any radix.
  static bool _drawsValue(CxpSignalValue value) {
    final state = value.effectiveState;
    return (state == CxpSignalState.known ||
            state == CxpSignalState.x ||
            state == CxpSignalState.z) &&
        value.value != null;
  }

  List<SchematicValueLabel> _labels() => <SchematicValueLabel>[
    for (final target in _targets)
      if (_values[target.netName] case final value?)
        SchematicValueLabel(
          x: target.anchor.dx,
          y: target.anchor.dy,
          text: waveformValueText(value),
        ),
  ];

  void _publish(WaveformValuesState next) {
    if (next == _state) return;
    _state = next;
    onChanged?.call(next);
  }
}

/// [value] as drawn beside its wire: a single bit as it is, a bus value in
/// the radix it came in, marked the way Verilog writes a based number
/// (`'h0f`, `'b0101`, `'o17`; decimal unmarked). A radix this build does not
/// know is shown as the text it came in, never converted (CXP §9.14.1).
String waveformValueText(CxpSignalValue value) {
  final text = value.value ?? '';
  if ((value.width ?? 0) <= 1) return text;
  return switch (value.radix) {
    CxpSignalRadix.binary => "'b$text",
    CxpSignalRadix.octal => "'o$text",
    CxpSignalRadix.hex => "'h$text",
    _ => text,
  };
}
