// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_yosys/crux_yosys.dart';

/// A [YosysAvailabilityService] that answers both probes from fields and
/// spawns nothing: [availability] for `yosys -V`, [hasSlang] for
/// `help read_slang`. With [hold] set, `probeSlang` waits for it, so a test
/// can see the state before the answer. Counts each probe.
class FakeSlangAvailabilityService extends YosysAvailabilityService {
  /// Creates the fake.
  FakeSlangAvailabilityService({
    this.availability = const YosysAvailability.available(
      executablePath: '/fake/yosys',
      versionString: 'Yosys 0.70 (fake)',
    ),
    this.hasSlang = false,
    this.hold,
  });

  /// What `probe` answers.
  final YosysAvailability availability;

  /// What `probeSlang` answers.
  final bool hasSlang;

  /// When set, `probeSlang` answers only after this completes.
  final Future<void>? hold;

  /// How many times `probe` ran.
  int probes = 0;

  /// How many times `probeSlang` ran.
  int slangProbes = 0;

  @override
  Future<YosysAvailability> probe() async {
    probes++;
    return availability;
  }

  @override
  Future<bool> probeSlang() async {
    slangProbes++;
    final wait = hold;
    if (wait != null) await wait;
    return hasSlang;
  }
}
