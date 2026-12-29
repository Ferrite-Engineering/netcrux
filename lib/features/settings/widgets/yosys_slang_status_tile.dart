// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/yosys/yosys_slang_support.dart';

/// Settings → Engines status line under the Yosys path: whether the
/// configured Yosys has the yosys-slang front end.
///
/// Reads [yosysSlangSupportProvider], which is cached and probes again when
/// the effective Yosys path changes. Each state has its own icon as well as
/// its own text, so the state does not rest on color alone.
class YosysSlangStatusTile extends ConsumerWidget {
  /// Creates the status line.
  const YosysSlangStatusTile({super.key});

  /// Key of the line's text, so tests find it locale-independently.
  static const Key textKey = Key('settingsYosysSlangStatusText');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = L10N.of(context);
    final colors = Theme.of(context).colorScheme;
    final support = ref.watch(yosysSlangSupportProvider);
    final (IconData icon, Color color, String text) = switch (support) {
      AsyncData(value: YosysSlangSupport.present) => (
        Icons.check_circle_outline,
        colors.tertiary,
        l10n.settingsYosysSlangPresent,
      ),
      AsyncData(value: YosysSlangSupport.absent) => (
        Icons.info_outline,
        colors.onSurfaceVariant,
        l10n.settingsYosysSlangAbsent,
      ),
      AsyncData(value: YosysSlangSupport.probeFailed) || AsyncError() => (
        Icons.error_outline,
        colors.error,
        l10n.settingsYosysSlangProbeFailed,
      ),
      _ => (
        Icons.hourglass_empty,
        colors.onSurfaceVariant,
        l10n.settingsYosysSlangChecking,
      ),
    };
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: color);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Semantics(
        liveRegion: true,
        container: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            ExcludeSemantics(child: Icon(icon, size: 16, color: color)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, key: textKey, style: style),
            ),
          ],
        ),
      ),
    );
  }
}
