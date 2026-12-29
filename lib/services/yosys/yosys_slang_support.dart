// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/services/yosys/yosys_availability_provider.dart';

/// Whether the configured Yosys has the yosys-slang front end (`read_slang`),
/// which reads SystemVerilog the built-in `read_verilog` refuses.
enum YosysSlangSupport {
  /// Yosys ran and `help read_slang` printed the command's usage.
  present,

  /// Yosys ran and has no `read_slang` command (Homebrew's Yosys).
  absent,

  /// Yosys itself did not run (not found, timed out, failed, or its version
  /// banner could not be read), so nothing can be said about yosys-slang.
  probeFailed,
}

/// The [YosysSlangSupport] of the Yosys [availability] describes: probe
/// failed when it is not usable (and then [probeSlang] is never called),
/// otherwise present or absent as [probeSlang] answers.
///
/// [probeSlang] is `YosysAvailabilityService.probeSlang`, which also answers
/// `false` when `help read_slang` times out; such a Yosys reads as absent,
/// which is what elaboration does with it too (it never reads with yosys-slang
/// on a `false` probe).
Future<YosysSlangSupport> yosysSlangSupportOf(
  YosysAvailability availability,
  Future<bool> Function() probeSlang,
) async {
  if (!availability.isAvailable) return YosysSlangSupport.probeFailed;
  return await probeSlang()
      ? YosysSlangSupport.present
      : YosysSlangSupport.absent;
}

/// The configured Yosys's [YosysSlangSupport], for Settings > Engines.
///
/// Cached for the life of the app; rebuilt, and so probed again, when the
/// effective Yosys path changes, because both providers it watches are
/// rebuilt then. It reuses the availability probe the rest of the app shares,
/// so it adds only the `help read_slang` run (itself cached per executable
/// path by the service).
final yosysSlangSupportProvider = FutureProvider<YosysSlangSupport>((
  ref,
) async {
  final service = ref.watch(yosysAvailabilityServiceProvider);
  final availability = await ref.watch(yosysAvailabilityProvider.future);
  return await yosysSlangSupportOf(availability, service.probeSlang);
}, name: 'yosysSlangSupportProvider');
