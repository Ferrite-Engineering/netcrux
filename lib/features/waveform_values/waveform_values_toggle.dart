// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_cxp/crux_cxp.dart' show CxpTime;
import 'package:crux_ide_layout/crux_ide_layout.dart' show announceCrux;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/features/waveform_values/waveform_values_providers.dart';
import 'package:netcrux/features/waveform_values/waveform_values_session.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// View > Show Values from WaveCrux and its palette entry, for the tab whose
/// container is [tab]: shows or hides the values on that tab's schematic and
/// says which, since there may be no cursor yet to draw anything. Free in
/// every tier, as every cross-probe is.
void toggleWaveformValues(BuildContext context, ProviderContainer tab) {
  tab.read(waveformValuesVisibleProvider.notifier).toggle();
  final l10n = L10N.of(context);
  announceCrux(
    context,
    tab.read(waveformValuesVisibleProvider)
        ? l10n.waveformValuesShownAnnouncement
        : l10n.waveformValuesHiddenAnnouncement,
  );
}

/// The status bar's word on [state]: the time the drawn values are for,
/// that it waits for a cursor, or null while the toggle is off.
String? waveformValuesStatusText(L10N l10n, WaveformValuesState state) =>
    switch (state.status) {
      WaveformValuesStatus.off => null,
      WaveformValuesStatus.waiting => l10n.statusBarWaveformValuesWaiting,
      WaveformValuesStatus.shown => l10n.statusBarWaveformValuesAt(
        waveformTimeText(l10n, state.time!),
      ),
    };

/// [time] as a person reads it: `41250 ps`, or a tick count of the peer's
/// trace when it declares no timescale.
String waveformTimeText(L10N l10n, CxpTime time) {
  final wire = time.toJson();
  if (time.isTicks) return l10n.waveformValuesTicks(wire);
  final unit = RegExp(r'[a-z]+$').firstMatch(wire);
  if (unit == null) return wire;
  return '${wire.substring(0, unit.start)} ${unit.group(0)}';
}
