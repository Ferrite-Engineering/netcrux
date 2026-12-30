// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding_kind.dart';

/// What the power and ground check looked at, so "no findings" reads as a
/// result rather than an absence.
@immutable
class PowerGroundCheckedCounts {
  /// Creates the counts.
  const PowerGroundCheckedCounts({
    required this.instances,
    required this.supplyPins,
    required this.supplyNets,
  });

  /// Nothing checked.
  static const PowerGroundCheckedCounts none = PowerGroundCheckedCounts(
    instances: 0,
    supplyPins: 0,
    supplyNets: 0,
  );

  /// Cell instances whose type is a library cell with a `pg_pin`.
  final int instances;

  /// The `pg_pin`s of those instances, connected or not.
  final int supplyPins;

  /// The nets (not constants) that carry at least one connected supply pin.
  final int supplyNets;

  /// The results' JSON form.
  Map<String, Object?> toJson() => <String, Object?>{
    'instances': instances,
    'supplyPins': supplyPins,
    'supplyNets': supplyNets,
  };

  @override
  bool operator ==(Object other) =>
      other is PowerGroundCheckedCounts &&
      other.instances == instances &&
      other.supplyPins == supplyPins &&
      other.supplyNets == supplyNets;

  @override
  int get hashCode => Object.hash(instances, supplyPins, supplyNets);
}

/// The result of one power and ground check.
///
/// Either the check ran and [findings] is its answer (empty for a clean
/// design), or [notRunState] says why there is no answer. Never both: when the
/// check did not run, [findings] holds at most the shadowed-cells note that
/// explains a `pg/no-checked-cells` state.
@immutable
class PowerGroundAnalysisResult {
  /// Creates a result. [findings] are sorted by severity, rule id and path.
  PowerGroundAnalysisResult({
    required List<PowerGroundFinding> findings,
    this.notRunState,
    this.counts = PowerGroundCheckedCounts.none,
    this.analysisDuration = Duration.zero,
  }) : assert(
         notRunState == null || notRunState.isNotRunState,
         'notRunState is one of the four not-run states',
       ),
       findings = List<PowerGroundFinding>.unmodifiable(
         List<PowerGroundFinding>.of(findings)
           ..sort(comparePowerGroundFindings),
       );

  /// The result before any check has run.
  static final PowerGroundAnalysisResult empty = PowerGroundAnalysisResult(
    findings: const <PowerGroundFinding>[],
  );

  /// The findings, most severe first.
  final List<PowerGroundFinding> findings;

  /// Why the check gave no finding list, or `null` when it ran.
  final PowerGroundFindingKind? notRunState;

  /// What was checked.
  final PowerGroundCheckedCounts counts;

  /// How long the check took.
  final Duration analysisDuration;

  /// Whether this is [empty]: no check has produced it.
  bool get isEmpty => identical(this, empty);

  /// The finding with [id], or `null`.
  PowerGroundFinding? findingById(String id) {
    for (final f in findings) {
      if (f.id == id) return f;
    }
    return null;
  }

  /// How many findings have [severity].
  int countOf(PowerGroundSeverity severity) =>
      findings.where((f) => f.severity == severity).length;

  /// The results' JSON form, without the duration (it differs per run).
  Map<String, Object?> toJson() => <String, Object?>{
    'state': notRunState?.ruleId,
    'counts': counts.toJson(),
    'findings': <Object?>[for (final f in findings) f.toJson()],
  };
}
