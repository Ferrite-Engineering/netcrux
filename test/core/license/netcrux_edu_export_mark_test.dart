// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_license/crux_license.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/license/netcrux_edu_export_mark.dart';

import '../../helpers/license_status_fixtures.dart';

// The suite's English export mark, written out by hand rather than taken
// from the code under test.
const String _mark = 'Made with NetCrux Educational · Non-commercial use only';

void main() {
  group('netcruxEduExportMark', () {
    test('an educational licence marks the export with NetCrux', () {
      expect(netcruxEduExportMark(activeLicenseStatus(LicenseTier.edu)), _mark);
    });

    test('open core, Pro and Enterprise leave the export unmarked', () {
      expect(netcruxEduExportMark(CruxLicenseStatus.openCore), isNull);
      expect(
        netcruxEduExportMark(activeLicenseStatus(LicenseTier.pro)),
        isNull,
      );
      expect(
        netcruxEduExportMark(activeLicenseStatus(LicenseTier.enterprise)),
        isNull,
      );
    });

    test('an expired educational licence is open core and unmarked', () {
      const expired = CruxLicenseStatus(
        activation: CruxLicenseActivation.expired,
      );
      expect(netcruxEduExportMark(expired), isNull);
    });
  });
}
