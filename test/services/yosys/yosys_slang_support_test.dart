// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/services/yosys/yosys_availability_provider.dart';
import 'package:netcrux/services/yosys/yosys_slang_support.dart';

import '../../helpers/fake_slang_availability_service.dart';

void main() {
  group('yosysSlangSupportOf', () {
    const available = YosysAvailability.available(
      executablePath: '/fake/yosys',
      versionString: 'Yosys 0.70',
    );

    test(
      'a Yosys that ran is present or absent as probeSlang answers',
      () async {
        expect(
          await yosysSlangSupportOf(available, () async => true),
          YosysSlangSupport.present,
        );
        expect(
          await yosysSlangSupportOf(available, () async => false),
          YosysSlangSupport.absent,
        );
      },
    );

    for (final unusable in <YosysAvailability>[
      const YosysAvailability.notFound(),
      const YosysAvailability.unusable(
        path: '/fake/yosys',
        reason: YosysUnavailableReason.probeTimedOut,
      ),
      const YosysAvailability.unusable(
        path: '/fake/yosys',
        reason: YosysUnavailableReason.execFailed,
      ),
    ]) {
      test('a Yosys that did not run (${unusable.unavailableReason}) is '
          'probe failed, and probeSlang is never asked', () async {
        var asked = false;
        expect(
          await yosysSlangSupportOf(unusable, () async {
            asked = true;
            return true;
          }),
          YosysSlangSupport.probeFailed,
        );
        expect(asked, isFalse);
      });
    }
  });

  group('yosysSlangSupportProvider', () {
    test('answers from the app service and caches the answer', () async {
      final service = FakeSlangAvailabilityService(hasSlang: true);
      final container = ProviderContainer(
        overrides: [
          yosysAvailabilityServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);
      expect(
        await container.read(yosysSlangSupportProvider.future),
        YosysSlangSupport.present,
      );
      expect(
        await container.read(yosysSlangSupportProvider.future),
        YosysSlangSupport.present,
      );
      expect(service.probes, 1);
      expect(service.slangProbes, 1);
    });
  });
}
