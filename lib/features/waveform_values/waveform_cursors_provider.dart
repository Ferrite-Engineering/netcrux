// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

/// The wire name of the peer whose cursor NetCrux reads values at.
const String kWaveformValuesPeerProduct = 'wavecrux';

/// Where a WaveCrux window's time cursor is, from its last `notify_cursor`
/// (CXP §9.12).
@immutable
class WaveformCursor {
  /// Creates a cursor record.
  const WaveformCursor({
    required this.peerId,
    required this.time,
    required this.sequence,
    this.designId,
    this.traceId,
  });

  /// The peer that sent it.
  final String peerId;

  /// The cursor's time: with a unit, or a tick count of the peer's trace,
  /// which is only ever sent back to that peer with [traceId].
  final CxpTime time;

  /// The design the peer's trace belongs to, when it said.
  final String? designId;

  /// The peer's own name for the trace, sent back in every request.
  final String? traceId;

  /// Order of arrival across all peers: the larger, the more recent.
  final int sequence;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WaveformCursor &&
          other.peerId == peerId &&
          other.time == time &&
          other.designId == designId &&
          other.traceId == traceId &&
          other.sequence == sequence);

  @override
  int get hashCode => Object.hash(peerId, time, designId, traceId, sequence);
}

/// The cursor of every connected WaveCrux window that answers signal-value
/// requests, by peer id. App-wide: a cursor belongs to a peer, and each tab
/// picks the one on its own design ([waveformCursorFor]).
///
/// A peer's entry goes the moment it says it has no cursor or leaves the
/// peer list (it disconnected, the server stopped, or the organization's
/// allowlist dropped it), so a tab never shows values from a peer that is
/// gone.
final NotifierProvider<WaveformCursors, Map<String, WaveformCursor>>
waveformCursorsProvider =
    NotifierProvider<WaveformCursors, Map<String, WaveformCursor>>(
      WaveformCursors.new,
      name: 'waveformCursorsProvider',
    );

/// Backs [waveformCursorsProvider].
class WaveformCursors extends Notifier<Map<String, WaveformCursor>> {
  int _sequence = 0;

  @override
  Map<String, WaveformCursor> build() {
    ref.listen<List<PeerIdentity>>(cruxCxpPeersProvider, (_, peers) {
      retainPeers(<String>{for (final peer in peers) peer.peerId});
    });
    return const <String, WaveformCursor>{};
  }

  /// A `notify_cursor` from [from]. Only a WaveCrux peer that advertises
  /// `request_signal_values` is followed (CXP §9.13: a requester asks only a
  /// peer that answers); a `null` time removes the peer's cursor.
  void receive(NotifyCursor message, PeerIdentity from) {
    if (from.productName != kWaveformValuesPeerProduct ||
        !from.capabilities.contains(CxpMessageKind.requestSignalValues)) {
      return;
    }
    final time = message.time;
    if (time == null) {
      if (!state.containsKey(from.peerId)) return;
      state = Map<String, WaveformCursor>.of(state)..remove(from.peerId);
      return;
    }
    state = <String, WaveformCursor>{
      ...state,
      from.peerId: WaveformCursor(
        peerId: from.peerId,
        time: time,
        designId: message.designId,
        traceId: message.traceId,
        sequence: ++_sequence,
      ),
    };
  }

  /// Drops the cursor of every peer not in [peerIds].
  void retainPeers(Set<String> peerIds) {
    if (state.keys.every(peerIds.contains)) return;
    state = <String, WaveformCursor>{
      for (final entry in state.entries)
        if (peerIds.contains(entry.key)) entry.key: entry.value,
    };
  }
}

/// The most recent cursor among [cursors] on the design [designId], or null
/// when [designId] is null or no peer's cursor names it.
///
/// A cursor that names no design is never taken: values read from a trace
/// of another design would be drawn on wires they do not belong to.
WaveformCursor? waveformCursorFor(
  Map<String, WaveformCursor> cursors,
  String? designId,
) {
  if (designId == null) return null;
  WaveformCursor? latest;
  for (final cursor in cursors.values) {
    if (cursor.designId != designId) continue;
    if (latest == null || cursor.sequence > latest.sequence) latest = cursor;
  }
  return latest;
}
