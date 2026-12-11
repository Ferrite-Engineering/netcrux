// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:crux_telemetry/crux_telemetry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/hierarchy/providers/scope_flash_notifier.dart';
import 'package:netcrux/features/inspector/providers/received_timing_path_provider.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/features/viewer/providers/reveal_request_notifier.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/services/remote/cxp/cxp_inbound_handler.dart';
import 'package:netcrux/services/remote/cxp/cxp_outbound_emitter_controller.dart';
import 'package:netcrux/services/remote/cxp/netcrux_cxp_binding.dart';

import '../../../helpers/cxp_runtime_rig.dart';
import '../../../helpers/formal_flow_design.dart';
import '../../../helpers/wait_for.dart';
import 'cxp_test_barrier.dart';

/// A selection NetCrux applies because a peer asked for it is not sent back
/// out as NetCrux's own. With "Broadcast selection automatically" on in two
/// apps that both echoed what they received, a cross-probe of a timing path
/// (two registers) bounced between them without end, hundreds of messages a
/// second each way.
///
/// The inbound side is the real [NetcruxCxpRequestHandler]; the outbound side
/// is the real [CxpOutboundEmitterController] over a running CXP runtime, read
/// by a subscribed peer. Every "nothing went out" is made deterministic the
/// same way: a user selection follows on the same socket, and once it has
/// arrived nothing sent before it can still be in flight. The expected list is
/// the user's broadcast alone; an echo would add a message ahead of it. (A
/// register cell goes out under the net it drives: `full_reg` as `top.full`.)
void main() {
  const peer = PeerIdentity(
    peerId: 'wavecrux-echo',
    productName: 'wavecrux',
    productVersion: '1.2.1',
  );

  late _Rig rig;

  setUp(() async {
    rig = await _Rig.start();
    addTearDown(rig.dispose);
  });

  group('an inbound notify_selection', () {
    test('of a signal moves the selection and sends nothing back', () async {
      rig.handler.selection(
        const NotifySelection(
          elements: <ElementId>[
            ElementId(kind: ElementKind.signal, path: 'top.full'),
          ],
        ),
        peer,
      );
      await rig.settle();
      expect(rig.tab.read(selectedElementProvider).isEmpty, isFalse);

      await rig.userSelectsCell('full_reg');

      expect(rig.paths(), <String>['top.full']);
    });

    test('of a two-register timing path selects both and sends nothing '
        'back', () async {
      rig.handler.selection(_timingPath, peer);
      await rig.settle();
      expect(rig.tab.read(selectedElementProvider).elements.length, 3);

      await rig.userSelectsCell('full_reg');

      expect(rig.paths(), <String>['top.full']);
    });
  });

  group('an inbound request_highlight', () {
    test('of a signal sends nothing back', () async {
      final ack = await rig.highlight(ElementKind.signal, 'top.full');
      expect(ack.honored, isTrue, reason: ack.reason);
      await rig.settle();

      await rig.userSelectsCell('full_reg');

      expect(rig.paths(), <String>['top.full']);
    });

    test('of an end register after a timing path sends nothing back', () async {
      rig.handler.selection(_timingPath, peer);
      await rig.settle();
      // SimCrux's "Cross-probe to" follows the path with a directed highlight
      // of its endpoint, which keeps the path and moves its primary.
      final ack = await rig.highlight(ElementKind.signal, 'top.cnt_q');
      expect(ack.honored, isTrue, reason: ack.reason);
      await rig.settle();

      await rig.userSelectsCell('full_reg');

      expect(rig.paths(), <String>['top.full']);
    });
  });

  group('a user selection after an inbound one', () {
    test('of the very element the peer selected still goes out', () async {
      final ack = await rig.highlight(ElementKind.cell, 'top.u_sub.state_reg');
      expect(ack.honored, isTrue, reason: ack.reason);
      await rig.settle();

      // A plain click on the element already selected for the peer.
      await rig.userSelectsCell('state_reg');

      expect(rig.paths(), <String>['top.u_sub.state']);
    });

    test('of the element already selected by the user stays silent', () async {
      await rig.userSelectsCell('full_reg');
      rig.tab
          .read(selectedElementProvider.notifier)
          .select(const SelectedElement.cell(cellId: 'full_reg'));
      await cxpRoundTripBarrier(rig.client);

      expect(rig.paths(), <String>['top.full']);
    });
  });
}

/// A worst path from an implementation run, as SimCrux sends it: the
/// `timing_path`, then its start and end registers.
const NotifySelection _timingPath = NotifySelection(
  elements: <ElementId>[
    ElementId(kind: ElementKind.timingPath, path: 'run_1/1'),
    ElementId(kind: ElementKind.signal, path: 'top.cnt_q'),
    ElementId(kind: ElementKind.signal, path: 'top.full'),
  ],
  metadata: <String, Object?>{cxpMappingMetadataKey: 'register'},
);

const PeerIdentity _requester = PeerIdentity(
  peerId: 'simcrux-echo',
  productName: 'simcrux',
  productVersion: '1.2.1',
);

class _RecordingTelemetry implements TelemetryService {
  @override
  void record(TelemetryEvent event) {}
}

/// A running CXP runtime with a peer subscribed to `notify_selection`, a root
/// and a tab container shaped like production's, NetCrux's inbound handler
/// over the tab, and the outbound emitter on the tab's selection.
class _Rig {
  _Rig._(this._tmp, this.server, this.client);

  static Future<_Rig> start() async {
    final tmp = Directory.systemTemp.createTempSync('netcrux_cxp_echo_');
    final server = CxpRuntimeRig(manifestDirectory: '${tmp.path}/peers');
    await server.start();
    final client = LocalCxpClient(
      selfIdentity: const PeerIdentity(
        peerId: 'echo-observer',
        productName: 'wavecrux',
        productVersion: '0.0.0-test',
      ),
    );
    await client.connect(
      host: '127.0.0.1',
      port: server.boundPort!,
      token: cxpProcessAuthToken,
    );
    client.send(
      const Subscribe(
        subscriptions: <CxpSubscription>[
          CxpSubscription(messageKind: CxpMessageKind.notifySelection),
        ],
      ),
    );
    await cxpRoundTripBarrier(client);
    final rig = _Rig._(tmp, server, client);
    await rig._build();
    return rig;
  }

  final Directory _tmp;
  final CxpRuntimeRig server;
  final LocalCxpClient client;
  final NetlistModel model = formalFlowDesign();
  final List<NotifySelection> received = <NotifySelection>[];
  late final ProviderContainer root;
  late final ProviderContainer tab;
  late final NetcruxCxpRequestHandler handler;
  late final CxpOutboundEmitterController emitter;

  Future<void> _build() async {
    client.inbound.listen((m) {
      final message = m.message;
      if (message is NotifySelection) received.add(message);
    });
    root = ProviderContainer(
      overrides: <Override>[
        cruxCxpProductBindingProvider.overrideWithValue(kNetcruxCxpBinding),
        cruxCxpRuntimeProvider.overrideWith((ref) async => server.runtime),
        telemetryServiceProvider.overrideWithValue(_RecordingTelemetry()),
        cruxCxpAttentionRequesterProvider.overrideWithValue(() {}),
      ],
    );
    await root.read(cruxCxpRuntimeProvider.future);
    tab = ProviderContainer(
      parent: root,
      overrides: <Override>[
        currentProjectProvider.overrideWith(CurrentProject.new),
        hierarchyTreeProvider.overrideWith(HierarchyTreeNotifier.new),
        selectedElementProvider.overrideWith(SelectedElementNotifier.new),
        traceOverlayProvider.overrideWith(TraceOverlayNotifier.new),
        revealRequestProvider.overrideWith(RevealRequestNotifier.new),
        scopeFlashProvider.overrideWith(ScopeFlashNotifier.new),
        receivedTimingPathProvider.overrideWith(ReceivedTimingPathNotifier.new),
        currentLaidOutGraphProvider.overrideWith((ref) async {
          final scope = ref.watch(hierarchyTreeProvider).selected;
          return scope == null
              ? LaidOutGraph.empty
              : laidOutScope(model, scope);
        }),
      ],
    );
    tab.read(hierarchyTreeProvider.notifier).setModel(model);
    emitter = CxpOutboundEmitterController(tab);
    handler = NetcruxCxpRequestHandler(
      rootContainer: root,
      activeTabContainerLookup: () => tab,
      selectionFramer: (_) => true,
      elementFramer: (_, _) => true,
      revealInspector: () {},
    );
  }

  Future<CruxCxpHandlerResult> highlight(ElementKind kind, String path) =>
      handler.highlight(
        RequestHighlight(
          element: ElementId(kind: kind, path: path),
        ),
        _requester,
      );

  /// Lets the fire-and-forget selection work and the layout listeners run.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// A plain click on cell [cellId] in the scope on screen, and the wait for
  /// its broadcast: everything sent before it has arrived by then.
  Future<void> userSelectsCell(String cellId) async {
    final before = received.length;
    tab
        .read(selectedElementProvider.notifier)
        .select(SelectedElement.cell(cellId: cellId));
    await waitFor(
      () => received.length > before,
      reason: 'the user selection of $cellId was never broadcast',
    );
    await cxpRoundTripBarrier(client);
  }

  /// The paths of every element broadcast so far, in order.
  List<String> paths() => <String>[
    for (final m in received)
      for (final e in m.elements) e.path,
  ];

  Future<void> dispose() async {
    emitter.dispose();
    await handler.dispose();
    tab.dispose();
    root.dispose();
    await client.dispose();
    await server.stop();
    try {
      _tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  }
}
