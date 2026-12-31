// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// View > Show Values from WaveCrux is off by default and each tab's own:
// the choice that cannot mislead (a tab that never asked shows no values).

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:crux_workspace/crux_workspace.dart' show TabId;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/shortcuts/menu_layout.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/features/waveform_values/waveform_values_providers.dart';
import 'package:netcrux/features/waveform_values/waveform_values_session.dart';
import 'package:netcrux/features/waveform_values/waveform_values_toggle.dart';
import 'package:netcrux/l10n/generated/app_localizations_en.dart';
import 'package:netcrux/services/workspace/netcrux_tab_overrides.dart';

void main() {
  late ProviderContainer root;
  late List<RequestSignalValues> asked;

  setUp(() {
    asked = <RequestSignalValues>[];
    root = ProviderContainer(
      overrides: [
        cruxCxpPeersProvider.overrideWithValue(const []),
        waveformValuesSenderProvider.overrideWithValue((peer, request) async {
          asked.add(request);
          return (delivered: false, ack: null, error: null, superseded: false);
        }),
      ],
    );
    addTearDown(root.dispose);
  });

  ProviderContainer tab() {
    final container = ProviderContainer(
      parent: root,
      overrides: netcruxTabOverridesFactory(TabId.generate()),
    );
    addTearDown(container.dispose);
    return container;
  }

  test('off by default, and each tab keeps its own choice', () {
    final a = tab();
    final b = tab();
    expect(a.read(waveformValuesVisibleProvider), isFalse);
    expect(a.read(waveformValuesProvider), WaveformValuesState.off);

    a.read(waveformValuesVisibleProvider.notifier).toggle();
    expect(a.read(waveformValuesVisibleProvider), isTrue);
    expect(b.read(waveformValuesVisibleProvider), isFalse);
    expect(b.read(waveformValuesProvider), WaveformValuesState.off);
  });

  test('on with no WaveCrux cursor on the design, it waits and asks '
      'nothing; off again, it is off', () async {
    final a = tab();
    final sub = a.listen(waveformValuesProvider, (_, _) {});
    addTearDown(sub.close);
    a.read(waveformValuesVisibleProvider.notifier).toggle();
    expect(a.read(waveformValuesProvider).status, WaveformValuesStatus.waiting);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(asked, isEmpty);
    a.read(waveformValuesVisibleProvider.notifier).toggle();
    expect(a.read(waveformValuesProvider), WaveformValuesState.off);
  });

  test('the View menu carries it, free in every edition', () {
    final view = kMenuLayout.values.expand((groups) => groups).expand((g) => g);
    expect(view, contains(NetcruxAction.showWaveformValues));
    expect(
      NetcruxAction.showWaveformValues.label(L10NEn()),
      'Show Values from WaveCrux',
    );
    expect(NetcruxAction.showWaveformValues.gatedFeature, isNull);
  });

  test('the status bar says the time the values are for', () {
    final l10n = L10NEn();
    expect(waveformValuesStatusText(l10n, WaveformValuesState.off), isNull);
    expect(
      waveformValuesStatusText(l10n, WaveformValuesState.waiting),
      'Waiting for a WaveCrux cursor on this design',
    );
    expect(
      waveformValuesStatusText(
        l10n,
        WaveformValuesState.shown(CxpTime.parse('41250ps'), const []),
      ),
      'Values from WaveCrux at 41250 ps',
    );
    expect(
      waveformValuesStatusText(
        l10n,
        WaveformValuesState.shown(CxpTime.parse('120'), const []),
      ),
      'Values from WaveCrux at tick 120',
    );
  });
}
