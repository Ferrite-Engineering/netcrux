// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// The label a summary box shows, such as `DFF ×812`: its group's name and
/// its count, the count formatted for the locale. Without [l10n] (a test
/// with no localizations) the English fallback
/// ([fanoutSummaryFallbackLabel]).
String fanoutSummaryLabel(FanoutSummary summary, L10N? l10n) {
  if (l10n == null) return fanoutSummaryFallbackLabel(summary);
  return l10n.schematicFanoutSummaryLabel(
    fanoutGroupName(summary, l10n),
    summary.count,
  );
}

/// The name of [summary]'s group: a cell type as
/// [fanoutCellTypeDisplayName] shows it, a submodule path as written (the
/// scope's own cells by name), a pin role's name, or module ports.
String fanoutGroupName(FanoutSummary summary, L10N l10n) {
  if (summary.groupKey == FanoutSummary.portsGroupKey) {
    return l10n.schematicFanoutGroupPorts;
  }
  switch (summary.groupBy) {
    case FanoutGroupBy.cellType:
      return fanoutCellTypeDisplayName(summary.groupKey);
    case FanoutGroupBy.module:
      return summary.groupKey.isEmpty
          ? l10n.schematicFanoutGroupThisScope
          : summary.groupKey;
    case FanoutGroupBy.pinRole:
      return switch (summary.pinRole) {
        FanoutPinRole.clock => l10n.schematicFanoutRoleClock,
        FanoutPinRole.reset => l10n.schematicFanoutRoleReset,
        FanoutPinRole.enable => l10n.schematicFanoutRoleEnable,
        FanoutPinRole.data || null => l10n.schematicFanoutRoleData,
      };
  }
}
