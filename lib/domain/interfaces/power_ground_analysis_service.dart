// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/power_ground/power_ground_analysis_result.dart';

/// Extension-point service behind the Power and Ground pane.
///
/// Checks the loaded netlist's power and ground connections against the
/// `pg_pin` declarations of the project's cell libraries (each pin's
/// `pg_type`, never its name) and returns a [PowerGroundAnalysisResult]:
/// unconnected supply pins, rails nothing powers, shorts between power and
/// ground, pins on a rail of the opposite class, or the reason the check did
/// not run (no library, no `pg_pin`, no checked cell, a netlist written
/// without power). It never reports a clean result on missing data.
///
/// **Open core ships [NoopPowerGroundAnalysisService]** as the registered
/// default: `analyze` returns [PowerGroundAnalysisResult.empty] and
/// `analysisInvalidated` never emits. The Pro overlay registers the concrete
/// service through its overrides.
abstract interface class PowerGroundAnalysisService {
  /// Checks the loaded netlist and returns the result.
  Future<PowerGroundAnalysisResult> analyze();

  /// Emits when the inputs of the last result change (the netlist was
  /// re-elaborated), so an open pane drops the stale result. The open-core
  /// default never emits.
  Stream<void> get analysisInvalidated;
}

/// Open-core default: no check, an empty result, no invalidations.
///
/// The open-core build mounts no Power and Ground pane; its actions stay
/// discoverable in the menu bar and the palette and are refused with a
/// "requires NetCrux Pro" notice.
class NoopPowerGroundAnalysisService implements PowerGroundAnalysisService {
  /// Creates the no-op service.
  const NoopPowerGroundAnalysisService();

  @override
  Future<PowerGroundAnalysisResult> analyze() async =>
      PowerGroundAnalysisResult.empty;

  @override
  Stream<void> get analysisInvalidated => const Stream<void>.empty();
}
