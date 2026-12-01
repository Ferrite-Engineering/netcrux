// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_license/crux_license.dart';

/// The product name the educational export mark carries. A brand, so it is
/// not localized.
const String kNetcruxEduMarkProductName = 'NetCrux';

/// The mark to stamp on a NetCrux visual export (PNG, SVG, review-minutes
/// Markdown) made under [status], or `null` for every tier but Educational.
///
/// Always English, whatever the interface language: an exported file is read
/// by whoever it is sent to, and the suite's exports and reports state the
/// license in one language. The status-bar chip's words are the shared
/// localized set (`cruxEduNoticeStringsOf`); NetCrux keeps no copy of them.
///
/// Never applied to data a tool reads back: the netlist JSON slice, session
/// and project files, color themes and shortcut maps stay byte-identical
/// under every license.
String? netcruxEduExportMark(CruxLicenseStatus status) =>
    cruxEduExportMark(status, kNetcruxEduMarkProductName);
