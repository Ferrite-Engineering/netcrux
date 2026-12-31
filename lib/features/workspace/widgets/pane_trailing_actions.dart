// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_ide_layout/crux_ide_layout.dart' show CruxIconButton;
import 'package:crux_keybindings/crux_keybindings.dart'
    show formatShortcutLabel;
import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/core/shortcuts/shortcut_bindings_provider.dart';
import 'package:netcrux/features/diagnostics/widgets/pane_render_stats_popover.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';

/// Key of the split button in a pane's tab bar. Shared with WaveCrux so a
/// cross-product test finds it the same way.
const Key kTabBarSplitPaneRightButtonKey = ValueKey<String>(
  'tabBarSplitPaneRightButton',
);

/// What follows the "+" slot of every pane's tab bar (supplied through
/// `PaneHost.paneTrailingActionsBuilder`): the Pane Render Stats `i` button,
/// then the split-pane-right button.
///
/// The split button is the tab bar's face of the Split Pane Right action, the
/// one the menu and the command palette offer: same label, the user's live
/// shortcut in the tooltip, and the same rule for when it applies
/// (`Workspace.canSplitPaneRight`: one pane and at least two tabs in it, so no
/// pane is ever left empty). It is absent rather than disabled when the rule
/// fails, as in WaveCrux, so a split workspace's panes carry no dead control.
class PaneTrailingActions extends ConsumerWidget {
  /// Creates the trailing actions.
  const PaneTrailingActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canSplit = ref.watch(
      netcruxWorkspaceProvider.select((ws) => ws.value?.canSplitPaneRight),
    );
    final l10n = L10N.of(context);
    final shortcut = formatShortcutLabel(
      ref.watch(shortcutBindingsProvider)[NetcruxAction.splitPaneRight],
    );
    final label = l10n.actionSplitPaneRight;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const PaneRenderStatsButton(),
        if (canSplit ?? false)
          CruxIconButton(
            key: kTabBarSplitPaneRightButtonKey,
            icon: const Icon(Icons.vertical_split),
            iconSize: 16,
            size: 24,
            tooltip: shortcut.isEmpty ? label : '$label  ($shortcut)',
            onPressed: () => unawaited(
              ref.read(netcruxWorkspaceProvider.notifier).splitPaneRight(),
            ),
          ),
      ],
    );
  }
}
