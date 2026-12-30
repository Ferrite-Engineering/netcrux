// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_settings_ui/crux_settings_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// Settings → Engines → High fan-out nets, and how their hidden sinks are
/// grouped.
///
/// A net with more sinks than the chosen number draws its first sinks in
/// name order and gathers the rest into summary boxes; Off leaves such a
/// net unrouted, as an implied global net. The choices are a few powers of
/// two around the default plus Off; a number saved by hand that is not
/// among them is offered as one more choice, so the control always shows
/// what is in force. The grouping row picks cell type, module or pin role.
class FanoutSummaryTile extends ConsumerWidget {
  /// Creates the tile showing [currentLimit] (`0` for off) and
  /// [currentGroupBy].
  const FanoutSummaryTile({
    required this.currentLimit,
    required this.currentGroupBy,
    super.key,
  });

  /// The numbers of sinks offered besides Off.
  static const List<int> choices = <int>[16, 32, 64, 128];

  /// The saved limit at build time.
  final int currentLimit;

  /// The saved grouping at build time.
  final FanoutGroupBy currentGroupBy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = L10N.of(context);
    final numbers = <int>{
      ...choices,
      if (currentLimit > 0) currentLimit,
    }.toList()..sort();
    final notifier = ref.read(appSettingsProvider.notifier);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: CruxFormRow(
            label: l10n.settingsFanoutSummaryLimitLabel,
            help: l10n.settingsFanoutSummaryLimitDescription,
            mergeSemantics: false,
            child: CruxSegmentedControl<int>(
              segments: <CruxSegment<int>>[
                for (final count in numbers)
                  CruxSegment<int>(
                    value: count,
                    label: l10n.settingsFanoutSummaryLimitChoice(count),
                  ),
                CruxSegment<int>(
                  value: 0,
                  label: l10n.settingsFanoutSummaryLimitOff,
                ),
              ],
              selected: currentLimit < 0 ? 0 : currentLimit,
              semanticLabel: l10n.settingsFanoutSummaryLimitLabel,
              onChanged: (limit) =>
                  unawaited(notifier.setFanoutSummaryLimit(limit)),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: CruxFormRow(
            label: l10n.settingsFanoutGroupByLabel,
            help: l10n.settingsFanoutGroupByDescription,
            mergeSemantics: false,
            child: CruxSegmentedControl<FanoutGroupBy>(
              segments: <CruxSegment<FanoutGroupBy>>[
                CruxSegment<FanoutGroupBy>(
                  value: FanoutGroupBy.cellType,
                  label: l10n.settingsFanoutGroupByCellType,
                ),
                CruxSegment<FanoutGroupBy>(
                  value: FanoutGroupBy.module,
                  label: l10n.settingsFanoutGroupByModule,
                ),
                CruxSegment<FanoutGroupBy>(
                  value: FanoutGroupBy.pinRole,
                  label: l10n.settingsFanoutGroupByPinRole,
                ),
              ],
              selected: currentGroupBy,
              semanticLabel: l10n.settingsFanoutGroupByLabel,
              onChanged: (groupBy) =>
                  unawaited(notifier.setFanoutGroupBy(groupBy)),
            ),
          ),
        ),
      ],
    );
  }
}
