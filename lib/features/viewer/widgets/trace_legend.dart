// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_a11y/crux_a11y.dart' show CruxFocusRing, CruxPressable;
import 'package:crux_material/crux_material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/features/viewer/providers/trace_overlay_notifier.dart';
import 'package:netcrux/features/viewer/rendering/trace_paint.dart';
import 'package:netcrux/features/viewer/services/clear_schematic_paint.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// The legend over the schematic of the traces on show: one row per trace,
/// oldest first, with a swatch of the colour the canvas draws it in, what it
/// started from and what kind of trace it is, and a button that removes it.
///
/// Shown whenever a trace is on show (a selection no longer clears the
/// traces, so the legend is where they are named and taken away); hidden
/// otherwise, and for an overlay set whole (a peer's cone), which has no
/// trace to list. Mounted by the tab content above the canvas's gesture
/// handler, so a click on it never reaches the canvas, and outside the
/// canvas's export boundary: the PNG export carries the colours, not this.
///
/// Escape with the focus in the legend clears every trace, as it does on
/// the canvas ([clearSchematicPaint], the one clear both share).
class TraceLegend extends ConsumerWidget {
  /// Creates the legend.
  const TraceLegend({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overlay = ref.watch(traceOverlayProvider);
    final layers = overlay.layers;
    if (layers.isEmpty) return const SizedBox.shrink();
    final l10n = L10N.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.traceLegendSemantics(layers.length),
      child: Focus(
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            clearSchematicPaint(ref.read);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Material(
          key: const ValueKey<String>('traceLegend'),
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.94),
          elevation: 2,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Semantics(
                    header: true,
                    child: Text(
                      l10n.traceLegendTitle,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final layer in layers)
                    _TraceLegendRow(
                      key: ValueKey<String>(
                        'traceLegendRow-${layer.colorSlot}',
                      ),
                      color: traceLayerColor(overlay, layer, theme.brightness),
                      entry: traceLegendEntry(l10n, layer),
                      onRemove: () => ref
                          .read(traceOverlayProvider.notifier)
                          .remove(layer.colorSlot),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The text of [layer]'s legend row: its root, then its kind.
String traceLegendEntry(L10N l10n, TraceLayer layer) {
  final kind = switch ((layer.source, layer.mode)) {
    (TraceSource.fanTrace, TraceOverlayMode.fanin) => l10n.traceLegendKindFanin,
    (TraceSource.fanTrace, TraceOverlayMode.fanout) =>
      l10n.traceLegendKindFanout,
    (TraceSource.coneOfInfluence, TraceOverlayMode.fanin) =>
      l10n.traceLegendKindConeFanin,
    (TraceSource.coneOfInfluence, TraceOverlayMode.fanout) =>
      l10n.traceLegendKindConeFanout,
    (TraceSource.xTrace, _) => l10n.traceLegendKindXTrace,
  };
  return l10n.traceLegendEntry(layer.rootLabel, kind);
}

class _TraceLegendRow extends StatelessWidget {
  const _TraceLegendRow({
    required this.color,
    required this.entry,
    required this.onRemove,
    super.key,
  });

  final Color color;
  final String entry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remove = L10N.of(context).traceLegendRemove(entry);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // The swatch is a short wire in the trace's colour, as the canvas
        // draws it.
        ExcludeSemantics(
          child: Container(
            width: 16,
            height: 4,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            entry,
            style: theme.textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 2),
        Tooltip(
          message: remove,
          excludeFromSemantics: true,
          child: CruxPressable(
            semanticLabel: remove,
            onPressed: onRemove,
            builder: (context, state) => CruxFocusRing(
              focused: state.focused,
              child: SizedBox.square(
                dimension: 24,
                child: Icon(
                  Icons.close,
                  size: 14,
                  color: state.hovered
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
