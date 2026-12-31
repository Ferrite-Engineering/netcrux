// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// View > Show Values from WaveCrux over real loopback sockets: NetCrux's
// shared CXP lifecycle with its own request handler, and a fake WaveCrux
// peer in a second root container (as two apps on one machine) that sends
// its cursor and answers request_signal_values with hand-written values.

import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/features/remote/providers/cxp_inbound_handler_holder_provider.dart';
import 'package:netcrux/features/waveform_values/waveform_cursors_provider.dart';
import 'package:netcrux/features/waveform_values/waveform_value_targets.dart';
import 'package:netcrux/features/waveform_values/waveform_values_session.dart';
import 'package:netcrux/services/remote/cxp/cxp_inbound_handler.dart';
import 'package:netcrux/services/remote/cxp/netcrux_cxp_binding.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/wait_for.dart';

/// The fake WaveCrux: answers from [values], by path, at [time]; a path it
/// does not hold is `unknown_path`, as a real trace answers it (CXP §9.13.2).
class _FakeWaveCrux extends CruxCxpRequestHandler {
  /// Each held signal as (bits, radix), most significant bit first.
  final Map<String, (String, String)> values = <String, (String, String)>{
    'top.a': ('1', CxpSignalRadix.binary),
    'top.bus': ('10100101', CxpSignalRadix.hex),
  };

  /// The instant every answer names.
  CxpTime time = CxpTime.parse('41250ps');

  final List<RequestSignalValues> asked = <RequestSignalValues>[];

  @override
  Future<CruxCxpSignalValuesResult> signalValues(
    RequestSignalValues request,
    PeerIdentity from,
  ) async {
    asked.add(request);
    return CruxCxpSignalValuesResult.read(
      time: time,
      root: 'tb.uut',
      traceId: request.traceId,
      values: <CxpSignalValue>[
        for (final e in request.elements)
          if (values[e.path] case (final bits, final radix))
            CxpSignalValue.fromBits(path: e.path, bits: bits, radix: radix)
          else
            CxpSignalValue.unread(
              path: e.path,
              state: CxpSignalState.unknownPath,
            ),
      ],
    );
  }
}

/// NetCrux's own handler, counting the cursors that reach it.
class _CountingHandler extends NetcruxCxpRequestHandler {
  _CountingHandler(ProviderContainer root)
    : super(rootContainer: root, activeTabContainerLookup: () => null);

  int cursors = 0;

  @override
  void cursor(NotifyCursor message, PeerIdentity from) {
    cursors++;
    super.cursor(message, from);
  }
}

const List<WaveformValueTarget> _targets = <WaveformValueTarget>[
  WaveformValueTarget(netName: 'a', path: 'top.a', anchor: Offset(10, 20)),
  WaveformValueTarget(netName: 'bus', path: 'top.bus', anchor: Offset(30, 40)),
  WaveformValueTarget(
    netName: 'gone',
    path: 'top.gone',
    anchor: Offset(50, 60),
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    dir = await Directory.systemTemp.createTemp('netcrux_waveform_values_');
  });

  tearDown(() => bestEffortDeleteTempDir(dir));

  ProviderContainer product(
    CruxCxpProductBinding binding, {
    CruxCxpRequestHandler? handler,
  }) {
    final container =
        ProviderContainer(
            overrides: [
              cruxCxpProductBindingProvider.overrideWithValue(binding),
              cruxCxpManifestDirectoryProvider.overrideWith(
                (_) async => dir.path,
              ),
              cruxCxpTransportAvailableProvider.overrideWithValue(true),
              cruxCxpLaunchSettingsProvider.overrideWithValue(
                const CruxCxpSettings(enabled: true, port: 0),
              ),
              if (handler != null)
                cruxCxpRequestHandlerProvider.overrideWithValue(handler)
              else
                // As the app binds it: the handler the workspace publishes.
                cruxCxpRequestHandlerProvider.overrideWith(
                  (ref) =>
                      ref.watch(netcruxInboundHandlerHolderProvider) ??
                      const CruxCxpRequestHandler(),
                ),
            ],
          )
          ..listen(cruxCxpPeersProvider, (_, _) {})
          ..listen(cruxCxpEventLogProvider, (_, _) {});
    addTearDown(container.dispose);
    return container;
  }

  test(
    'values at the cursor of a WaveCrux on this design are drawn with the '
    "peer's time; unknown_path draws nothing; the peer leaving clears them",
    () async {
      final fake = _FakeWaveCrux();
      final wave = product(
        const CruxCxpProductBinding(
          productName: 'wavecrux',
          defaultPort: 54321,
          prefsPrefix: 'wavecrux.',
          capabilities: <String>{
            CxpMessageKind.notifyCursor,
            CxpMessageKind.requestSignalValues,
          },
        ),
        handler: fake,
      );
      final waveRuntime = (await wave.read(cruxCxpRuntimeProvider.future))!;
      final net = product(kNetcruxCxpBinding);
      final netRuntime = (await net.read(cruxCxpRuntimeProvider.future))!;
      final handler = NetcruxCxpRequestHandler(
        rootContainer: net,
        activeTabContainerLookup: () => null,
      );
      addTearDown(handler.dispose);
      net.read(netcruxInboundHandlerHolderProvider.notifier).handler = handler;
      await waitFor(() => wave.read(cruxCxpPeersProvider).isNotEmpty);
      await waitFor(() => net.read(cruxCxpPeersProvider).isNotEmpty);

      // A tab on design d1, following what the tab's notifier follows.
      final session = WaveformValuesSession(
        send: netRuntime.requestSignalValues,
        debounce: Duration.zero,
      );
      addTearDown(session.dispose);
      void refresh() => session.update(
        enabled: true,
        cursor: waveformCursorFor(net.read(waveformCursorsProvider), 'd1'),
        targets: _targets,
        targetsKey: _targets,
      );
      net.listen(waveformCursorsProvider, (_, _) => refresh());
      refresh();
      expect(session.state.status, WaveformValuesStatus.waiting);

      // A cursor on another design is not followed.
      // Sent until it lands: the peer lists fill before NetCrux's
      // subscription to the cursor has reached the fake, and a cursor sent
      // before that goes nowhere (CXP §9.12, routing).
      await waitFor(
        () {
          waveRuntime.broadcast(
            NotifyCursor(
              time: CxpTime.parse('9ns'),
              designId: 'd2',
              traceId: 't2',
            ),
          );
          return net.read(waveformCursorsProvider).isNotEmpty;
        },
        interval: const Duration(milliseconds: 50),
        reason: 'the cursor',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(fake.asked, isEmpty);

      waveRuntime.broadcast(
        NotifyCursor(
          time: CxpTime.parse('41249ps'),
          designId: 'd1',
          traceId: 'tab-1',
        ),
      );
      await waitFor(
        () => session.state.status == WaveformValuesStatus.shown,
        reason: 'the values',
      );
      final asked = fake.asked.single;
      expect(asked.traceId, 'tab-1');
      expect(asked.elements.map((e) => e.path), [
        'top.a',
        'top.bus',
        'top.gone',
      ]);
      expect(session.state.time, CxpTime.parse('41250ps'));
      expect(session.state.labels.map((l) => (l.x, l.y, l.text)), [
        (10.0, 20.0, '1'),
        (30.0, 40.0, "'ha5"),
      ]);

      // The fake WaveCrux quits: the values clear as soon as NetCrux sees it go.
      await waveRuntime.stop();
      await waitFor(
        () => net.read(cruxCxpPeersProvider).isEmpty,
        reason: 'the peer to go',
      );
      expect(net.read(waveformCursorsProvider), isEmpty);
      expect(session.state.status, WaveformValuesStatus.waiting);
      expect(session.state.labels, isEmpty);
    },
  );

  test('a peer that does not answer request_signal_values is not '
      'followed', () async {
    final wave = product(
      const CruxCxpProductBinding(
        productName: 'wavecrux',
        defaultPort: 54321,
        prefsPrefix: 'wavecrux.',
      ),
      handler: const CruxCxpRequestHandler(),
    );
    final waveRuntime = (await wave.read(cruxCxpRuntimeProvider.future))!;
    final net = product(kNetcruxCxpBinding);
    await net.read(cruxCxpRuntimeProvider.future);
    final handler = _CountingHandler(net);
    addTearDown(handler.dispose);
    net.read(netcruxInboundHandlerHolderProvider.notifier).handler = handler;
    await waitFor(() => net.read(cruxCxpPeersProvider).isNotEmpty);
    await waitFor(
      () {
        waveRuntime.broadcast(
          NotifyCursor(time: CxpTime.parse('1ns'), designId: 'd1'),
        );
        return handler.cursors > 0;
      },
      interval: const Duration(milliseconds: 50),
      reason: 'the cursor to reach NetCrux',
    );
    expect(net.read(waveformCursorsProvider), isEmpty);
  });

  test('a cursor without a time withdraws the peer', () {
    final container = ProviderContainer(
      overrides: [cruxCxpPeersProvider.overrideWithValue(const [])],
    );
    addTearDown(container.dispose);
    const peer = PeerIdentity(
      peerId: 'wavecrux-1',
      productName: 'wavecrux',
      productVersion: '2.1.0',
      capabilities: <String>{CxpMessageKind.requestSignalValues},
    );
    final cursors = container.read(waveformCursorsProvider.notifier)
      ..receive(NotifyCursor(time: CxpTime.parse('1ns'), designId: 'd'), peer);
    expect(container.read(waveformCursorsProvider), hasLength(1));
    cursors.receive(NotifyCursor(time: null), peer);
    expect(container.read(waveformCursorsProvider), isEmpty);
  });
}
