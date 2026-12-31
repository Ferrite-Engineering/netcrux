// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/interfaces/power_ground_analysis_service.dart';

/// The active [PowerGroundAnalysisService].
///
/// Open core resolves it to [NoopPowerGroundAnalysisService]; the Pro overlay
/// overrides it per tab with the concrete check. A manual `Provider` (not
/// codegen) so the overlay can override it with `.overrideWith`, as the
/// reset-domain and CDC services are.
final powerGroundAnalysisServiceProvider = Provider<PowerGroundAnalysisService>(
  (ref) => const NoopPowerGroundAnalysisService(),
  name: 'powerGroundAnalysisServiceProvider',
);
