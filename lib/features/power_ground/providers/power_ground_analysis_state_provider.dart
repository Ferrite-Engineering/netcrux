// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/analysis/analysis_panel_kind.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_analysis_result.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding.dart';
import 'package:netcrux/domain/models/power_ground/power_ground_finding_kind.dart';
import 'package:netcrux/features/viewer/providers/analysis_dock_provider.dart';
import 'package:netcrux/services/power_ground/power_ground_analysis_service_provider.dart';

/// Per-tab state of the Power and Ground pane: the latest result and whether
/// it is current for the loaded design, the selected finding, which findings
/// are expanded, and the severity filter.
@immutable
class PowerGroundAnalysisState {
  /// Creates a snapshot.
  PowerGroundAnalysisState({
    PowerGroundAnalysisResult? result,
    this.hasCurrentResult = false,
    this.selectedFindingId,
    Set<String> expandedFindingIds = const <String>{},
    Set<PowerGroundSeverity> severityFilter = const <PowerGroundSeverity>{
      PowerGroundSeverity.error,
      PowerGroundSeverity.warning,
      PowerGroundSeverity.note,
    },
  }) : result = result ?? PowerGroundAnalysisResult.empty,
       expandedFindingIds = Set<String>.unmodifiable(expandedFindingIds),
       severityFilter = Set<PowerGroundSeverity>.unmodifiable(severityFilter);

  /// The latest result, or [PowerGroundAnalysisResult.empty].
  final PowerGroundAnalysisResult result;

  /// Whether [result] was computed for the design the tab has loaded now.
  final bool hasCurrentResult;

  /// The id of the selected finding, or `null`.
  final String? selectedFindingId;

  /// The ids of the findings whose pins or instance paths are shown.
  final Set<String> expandedFindingIds;

  /// The severities the pane lists.
  final Set<PowerGroundSeverity> severityFilter;

  /// The findings the pane lists, in result order.
  List<PowerGroundFinding> get visibleFindings => <PowerGroundFinding>[
    for (final f in result.findings)
      if (severityFilter.contains(f.severity)) f,
  ];

  /// Returns a copy with the given fields replaced.
  PowerGroundAnalysisState copyWith({
    PowerGroundAnalysisResult? result,
    bool? hasCurrentResult,
    String? selectedFindingId,
    bool clearSelectedFindingId = false,
    Set<String>? expandedFindingIds,
    Set<PowerGroundSeverity>? severityFilter,
  }) => PowerGroundAnalysisState(
    result: result ?? this.result,
    hasCurrentResult: hasCurrentResult ?? this.hasCurrentResult,
    selectedFindingId: clearSelectedFindingId
        ? null
        : (selectedFindingId ?? this.selectedFindingId),
    expandedFindingIds: expandedFindingIds ?? this.expandedFindingIds,
    severityFilter: severityFilter ?? this.severityFilter,
  );
}

/// Owns the per-tab [PowerGroundAnalysisState]. Re-bound per tab by the Pro
/// overlay, like the reset-domain and CDC pane states.
class PowerGroundAnalysisNotifier extends Notifier<PowerGroundAnalysisState> {
  @override
  PowerGroundAnalysisState build() {
    // A re-elaborated netlist makes the result stale: drop it rather than
    // keep showing findings about a design that is no longer loaded.
    final service = ref.watch(powerGroundAnalysisServiceProvider);
    final sub = service.analysisInvalidated.listen((_) => _onInvalidated());
    ref
      ..onDispose(sub.cancel)
      // Closing the pane by any route drops the selection.
      ..listen<List<AnalysisPanelKind>>(analysisDockProvider, (prev, next) {
        final wasOpen = prev?.contains(AnalysisPanelKind.powerGround) ?? false;
        if (wasOpen && !next.contains(AnalysisPanelKind.powerGround)) {
          clearSelection();
        }
      });
    return PowerGroundAnalysisState();
  }

  void _onInvalidated() {
    if (state.result.isEmpty && !state.hasCurrentResult) return;
    state = state.copyWith(
      result: PowerGroundAnalysisResult.empty,
      hasCurrentResult: false,
      clearSelectedFindingId: true,
      expandedFindingIds: const <String>{},
    );
  }

  /// Installs a fresh [result] and marks it current. The selection and the
  /// expanded rows are kept only for findings the new result still has.
  void setResult(PowerGroundAnalysisResult result) {
    final selected = state.selectedFindingId;
    final keep = selected != null && result.findingById(selected) != null;
    state = state.copyWith(
      result: result,
      hasCurrentResult: true,
      selectedFindingId: keep ? selected : null,
      clearSelectedFindingId: !keep,
      expandedFindingIds: <String>{
        for (final id in state.expandedFindingIds)
          if (result.findingById(id) != null) id,
      },
    );
  }

  /// Selects the finding with [id], or clears the selection for `null`.
  /// An unknown id is ignored.
  void selectFinding(String? id) {
    if (id == null) {
      clearSelection();
      return;
    }
    if (state.result.findingById(id) == null) return;
    state = state.copyWith(selectedFindingId: id);
  }

  /// Shows or hides the pins or instance paths of the finding with [id].
  void toggleExpanded(String id) {
    final next = Set<String>.of(state.expandedFindingIds);
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(expandedFindingIds: next);
  }

  /// Turns [severity] on or off in the filter.
  void toggleSeverity(PowerGroundSeverity severity) {
    final next = Set<PowerGroundSeverity>.of(state.severityFilter);
    if (!next.remove(severity)) next.add(severity);
    state = state.copyWith(severityFilter: next);
  }

  /// Clears the selected finding.
  void clearSelection() {
    if (state.selectedFindingId == null) return;
    state = state.copyWith(clearSelectedFindingId: true);
  }
}

/// The per-tab Power and Ground pane state.
final powerGroundAnalysisStateProvider =
    NotifierProvider<PowerGroundAnalysisNotifier, PowerGroundAnalysisState>(
      PowerGroundAnalysisNotifier.new,
      name: 'powerGroundAnalysisStateProvider',
    );
