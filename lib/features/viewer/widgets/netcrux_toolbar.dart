// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_cxp_ui/crux_cxp_ui.dart'
    show cruxCxpConnectedPeerCountProvider;
import 'package:crux_material/crux_material.dart';
import 'package:crux_toolbar/crux_toolbar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/core/shortcuts/action_category.dart';
import 'package:netcrux/core/shortcuts/action_tier_label.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/core/shortcuts/netcrux_action_context.dart';
import 'package:netcrux/core/shortcuts/netcrux_action_descriptor.dart';
import 'package:netcrux/core/shortcuts/netcrux_action_descriptors.dart';
import 'package:netcrux/core/shortcuts/shortcut_bindings_provider.dart';
import 'package:netcrux/features/viewer/providers/right_dock_provider.dart';
import 'package:netcrux/features/workspace/providers/netcrux_action_context_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// NetCrux's binding of the shared [CruxToolbar] to its own action catalog.
///
/// Everything structural — geometry, the `[common] │ [specific]` split, the
/// overflow slot and its edge fade, live-binding tooltips, per-action keys and
/// the semantics region — lives in `crux_toolbar` so all four products behave
/// identically. This widget supplies only NetCrux's item lists and wires
/// enablement to the descriptor table, exactly as the menu bar and command
/// palette do.
class NetcruxToolbar extends ConsumerWidget {
  /// Creates the NetCrux toolbar.
  const NetcruxToolbar({required this.onAction, super.key});

  /// Dispatches a selected action through the shared handler path.
  final void Function(NetcruxAction) onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = L10N.of(context);
    final ctx = ref.watch(netcruxActionContextProvider);
    final bindings = ref.watch(shortcutBindingsProvider);
    // Dock-aware glyph: lit only when the CXP tab is the one on screen.
    final crossProbeVisible = ref.watch(crossProbeShowingProvider);
    // The peer count rides the cross-probe button as a badge, so "is anyone
    // connected?" is answerable without opening the panel — the question the
    // descriptor comments explicitly wrestle with when they keep the panel
    // openable at zero peers.
    final peerCount = ref.watch(cruxCxpConnectedPeerCountProvider);
    // A button whose action needs a higher tier says so in its tooltip, as
    // its menu item does (" (PRO)"), so the toolbar never offers a Pro action
    // that reads like an open-core one.
    String tierTip(NetcruxAction action, String label) =>
        label + tierLabelSuffix(action.requiredTier, l10n);

    return CruxToolbar<NetcruxAction>(
      common: _visibleItems(ctx, [
        CruxToolbarButtonItem(
          action: NetcruxAction.openProject,
          icon: Icons.folder_open_outlined,
          tooltip: tierTip(NetcruxAction.openProject, l10n.actionOpenProject),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.saveSession,
          icon: Icons.save_outlined,
          tooltip: tierTip(NetcruxAction.saveSession, l10n.actionSaveSession),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.closeProject,
          icon: Icons.close,
          tooltip: tierTip(NetcruxAction.closeProject, l10n.actionCloseProject),
        ),
        const CruxToolbarSeparatorItem(),
        CruxToolbarButtonItem(
          action: NetcruxAction.openSearch,
          icon: Icons.search,
          tooltip: tierTip(NetcruxAction.openSearch, l10n.actionOpenSearch),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.showCrossProbePanel,
          icon: Icons.sensors_outlined,
          selectedIcon: Icons.sensors,
          isSelected: crossProbeVisible,
          badgeCount: peerCount,
          tooltip: tierTip(
            NetcruxAction.showCrossProbePanel,
            l10n.toolbarToggleCrossProbe,
          ),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.openSettings,
          icon: Icons.settings_outlined,
          tooltip: tierTip(NetcruxAction.openSettings, l10n.actionOpenSettings),
        ),
      ]),
      specific: _visibleItems(ctx, [
        CruxToolbarButtonItem(
          action: NetcruxAction.openSourceFiles,
          icon: Icons.note_add_outlined,
          tooltip: tierTip(
            NetcruxAction.openSourceFiles,
            l10n.actionOpenSourceFiles,
          ),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.openNetlistJson,
          icon: Icons.data_object,
          tooltip: tierTip(
            NetcruxAction.openNetlistJson,
            l10n.actionOpenNetlistJson,
          ),
        ),
        const CruxToolbarSeparatorItem(),
        CruxToolbarButtonItem(
          action: NetcruxAction.zoomIn,
          icon: Icons.zoom_in,
          tooltip: tierTip(NetcruxAction.zoomIn, l10n.actionZoomIn),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.zoomOut,
          icon: Icons.zoom_out,
          tooltip: tierTip(NetcruxAction.zoomOut, l10n.actionZoomOut),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.zoomFitAll,
          icon: Icons.fit_screen_outlined,
          tooltip: tierTip(NetcruxAction.zoomFitAll, l10n.actionZoomFitAll),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.zoomToSelection,
          icon: Icons.crop_free,
          tooltip: tierTip(
            NetcruxAction.zoomToSelection,
            l10n.actionZoomToSelection,
          ),
        ),
        const CruxToolbarSeparatorItem(),
        CruxToolbarButtonItem(
          action: NetcruxAction.jumpToTop,
          icon: Icons.vertical_align_top,
          tooltip: tierTip(NetcruxAction.jumpToTop, l10n.actionJumpToTop),
        ),
        CruxToolbarButtonItem(
          action: NetcruxAction.popOutScope,
          icon: Icons.arrow_upward,
          tooltip: tierTip(NetcruxAction.popOutScope, l10n.actionPopOutScope),
        ),
        const CruxToolbarSeparatorItem(),
        // Fan-in / fan-out / clear are the core netlist-tracing verbs and were
        // menu-only: three near-identical buttons would crowd the strip, so
        // they share one split slot. Tap runs the faced variant; long-press,
        // right-click, or the corner triangle offers the siblings.
        CruxToolbarSplitItem(
          id: 'trace',
          tooltip: l10n.toolbarTraceCluster,
          // The face stands for the cluster, so the hover names the group
          // and says which sibling a plain click runs; the menu changes it.
          faceTooltip: (faced) => l10n.toolbarTraceClusterFace(
            faced.label(l10n),
          ),
          variants: [
            CruxToolbarButtonItem(
              action: NetcruxAction.showFanin,
              icon: Icons.call_received,
              tooltip: tierTip(NetcruxAction.showFanin, l10n.actionShowFanin),
            ),
            CruxToolbarButtonItem(
              action: NetcruxAction.showFanout,
              icon: Icons.call_made,
              tooltip: tierTip(NetcruxAction.showFanout, l10n.actionShowFanout),
            ),
            CruxToolbarButtonItem(
              action: NetcruxAction.clearOverlay,
              icon: Icons.layers_clear_outlined,
              tooltip: tierTip(
                NetcruxAction.clearOverlay,
                l10n.actionClearOverlay,
              ),
            ),
          ],
        ),
      ]),
      isEnabled: (action) => isActionEnabled(action, ctx),
      onAction: onAction,
      shortcutOf: (action) => bindings[action],
      semanticsLabel: l10n.accessibilityToolbarRegion,
      overflow: CruxToolbarOverflowMenu<NetcruxAction>(
        groups: [
          for (final entry in groupedActionsFor(
            NetcruxActionSurface.menu,
            ctx,
          ).entries)
            if (entry.key != ActionCategory.app)
              CruxOverflowGroup<NetcruxAction>(
                label: entry.key.label(l10n),
                actions: entry.value,
              ),
        ],
        labelOf: (action) => action.label(l10n),
        isEnabled: (action) => isActionEnabled(action, ctx),
        shortcutOf: (action) => bindings[action],
        onAction: onAction,
        tooltip: l10n.toolbarOverflowActions,
      ),
    );
  }

  /// [items] without the buttons whose action is hidden under [ctx] — the
  /// browser build's desktop-only actions — and without the separators that
  /// would then lead, trail, or double up.
  static List<CruxToolbarItem<NetcruxAction>> _visibleItems(
    NetcruxActionContext ctx,
    List<CruxToolbarItem<NetcruxAction>> items,
  ) {
    final kept = <CruxToolbarItem<NetcruxAction>>[
      for (final item in items)
        if (item is! CruxToolbarButtonItem<NetcruxAction> ||
            isActionVisibleIn(item.action, NetcruxActionSurface.toolbar, ctx))
          item,
    ];
    final result = <CruxToolbarItem<NetcruxAction>>[];
    for (final item in kept) {
      final isSeparator = item is CruxToolbarSeparatorItem<NetcruxAction>;
      if (isSeparator &&
          (result.isEmpty ||
              result.last is CruxToolbarSeparatorItem<NetcruxAction>)) {
        continue;
      }
      result.add(item);
    }
    if (result.isNotEmpty &&
        result.last is CruxToolbarSeparatorItem<NetcruxAction>) {
      result.removeLast();
    }
    return result;
  }
}
