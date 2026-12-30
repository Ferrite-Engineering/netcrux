// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/interfaces/power_ground_analysis_service.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_analysis_result.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding_kind.dart';
import 'package:netcrux/features/power_ground/providers/power_ground_analysis_state_provider.dart';
import 'package:netcrux/services/power_ground/power_ground_analysis_service_provider.dart';

class _Service implements PowerGroundAnalysisService {
  final StreamController<void> invalidations =
      StreamController<void>.broadcast();

  @override
  Future<PowerGroundAnalysisResult> analyze() async =>
      PowerGroundAnalysisResult.empty;

  @override
  Stream<void> get analysisInvalidated => invalidations.stream;
}

PowerGroundFinding _net(String net, PowerGroundFindingKind kind) =>
    PowerGroundFinding(kind: kind, netPath: net);

PowerGroundAnalysisResult _result() => PowerGroundAnalysisResult(
  findings: <PowerGroundFinding>[
    _net('top.vfloat', PowerGroundFindingKind.supplyNetNotSourced),
    _net('top.VPWR', PowerGroundFindingKind.powerGroundShort),
    PowerGroundFinding(
      kind: PowerGroundFindingKind.untypedSupplyPins,
      cellType: 'NOTYPE',
      pinNames: const <String>['VDD'],
      instancePaths: PowerGroundBoundedList<String>(
        items: const <String>['top.u_nt'],
        total: 1,
      ),
    ),
  ],
);

void main() {
  test(
    'the open-core service is the no-op: empty result, no invalidations',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(powerGroundAnalysisServiceProvider);
      expect(service, isA<NoopPowerGroundAnalysisService>());
      expect((await service.analyze()).isEmpty, isTrue);
    },
  );

  test('findings sort by severity, then rule id, then path', () {
    final result = _result();
    expect(result.findings.map((f) => f.kind), <PowerGroundFindingKind>[
      PowerGroundFindingKind.powerGroundShort,
      PowerGroundFindingKind.supplyNetNotSourced,
      PowerGroundFindingKind.untypedSupplyPins,
    ]);
  });

  test('every rule id is the documented one, and the four not-run states '
      'are notes', () {
    expect(
      PowerGroundFindingKind.values.map((k) => k.ruleId),
      containsAll(<String>[
        'pg/no-liberty',
        'pg/no-supply-pins',
        'pg/no-checked-cells',
        'pg/netlist-unpowered',
        'pg/unconnected-supply-pin',
        'pg/module-unpowered',
        'pg/supply-net-not-sourced',
        'pg/power-ground-short',
        'pg/supply-pin-on-opposite-constant',
        'pg/well-tie-wrong-rail',
        'pg/well-bias-conflict',
        'pg/untyped-supply-pins',
        'pg/cells-shadowed-by-source',
      ]),
    );
    for (final k in PowerGroundFindingKind.values.where(
      (k) => k.isNotRunState,
    )) {
      expect(k.severity, PowerGroundSeverity.note, reason: k.ruleId);
    }
  });

  test('pg_type decides the class; a name never does', () {
    expect(
      PowerGroundSupplyClass.ofPgType('primary_power'),
      PowerGroundSupplyClass.power,
    );
    expect(
      PowerGroundSupplyClass.ofPgType('internal_ground'),
      PowerGroundSupplyClass.ground,
    );
    expect(
      PowerGroundSupplyClass.ofPgType('deepnwell'),
      PowerGroundSupplyClass.nBias,
    );
    expect(
      PowerGroundSupplyClass.ofPgType('pwell'),
      PowerGroundSupplyClass.pBias,
    );
    expect(
      PowerGroundSupplyClass.ofPgType(null),
      PowerGroundSupplyClass.untyped,
    );
    expect(
      PowerGroundSupplyClass.ofPgType('analog_power'),
      PowerGroundSupplyClass.untyped,
    );
  });

  group('PowerGroundAnalysisNotifier', () {
    late _Service service;
    late ProviderContainer container;

    setUp(() {
      service = _Service();
      container = ProviderContainer(
        overrides: [
          powerGroundAnalysisServiceProvider.overrideWithValue(service),
        ],
      );
    });

    tearDown(() {
      container.dispose();
      unawaited(service.invalidations.close());
    });

    PowerGroundAnalysisNotifier notifier() =>
        container.read(powerGroundAnalysisStateProvider.notifier);
    PowerGroundAnalysisState state() =>
        container.read(powerGroundAnalysisStateProvider);

    test('setResult installs a current result', () {
      notifier().setResult(_result());
      expect(state().hasCurrentResult, isTrue);
      expect(state().result.findings, hasLength(3));
    });

    test('an invalidation drops the stale result and the selection', () async {
      notifier().setResult(_result());
      final id = state().result.findings.first.id;
      notifier()
        ..selectFinding(id)
        ..toggleExpanded(id);
      service.invalidations.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(state().result.isEmpty, isTrue);
      expect(state().hasCurrentResult, isFalse);
      expect(state().selectedFindingId, isNull);
      expect(state().expandedFindingIds, isEmpty);
    });

    test('an unknown finding id is ignored', () {
      notifier()
        ..setResult(_result())
        ..selectFinding('pg/nothing|x');
      expect(state().selectedFindingId, isNull);
    });

    test('the severity filter hides a severity', () {
      notifier()
        ..setResult(_result())
        ..toggleSeverity(PowerGroundSeverity.error);
      expect(
        state().visibleFindings.map((f) => f.severity),
        isNot(contains(PowerGroundSeverity.error)),
      );
      expect(state().visibleFindings, hasLength(2));
    });

    test('a new result keeps the selection only when it still has it', () {
      notifier().setResult(_result());
      final id = state().result.findings.first.id;
      notifier()
        ..selectFinding(id)
        ..setResult(_result());
      expect(state().selectedFindingId, id);
      notifier().setResult(
        PowerGroundAnalysisResult(findings: const <PowerGroundFinding>[]),
      );
      expect(state().selectedFindingId, isNull);
    });
  });
}
