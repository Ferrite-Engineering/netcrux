// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/schematic/laid_out_graph.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/viewer/providers/reveal_request_notifier.dart';
import 'package:netcrux/features/viewer/providers/selected_element_notifier.dart';
import 'package:netcrux/features/viewer/rendering/fanout_summary_labels.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// The most rows of sinks the list shows at once; longer lists scroll.
const int _visibleRows = 12;

/// The height of one row of the list.
const double _rowHeight = 32;

/// Shows the sinks [summary] stands for in a menu at [globalPosition]: a
/// header with the box's label and count, then one row per sink in natural
/// order, built as they scroll into view, so a box of tens of thousands of
/// sinks opens at once. Choosing a row goes to that sink
/// ([goToFanoutSink]). Returns the chosen sink's pin id, or `null` when the
/// menu was dismissed.
Future<String?> showFanoutSummaryMenu({
  required BuildContext context,
  required WidgetRef ref,
  required Offset globalPosition,
  required FanoutSummary summary,
  required LaidOutGraph laidOut,
}) async {
  final l10n = L10N.of(context);
  // The menu is shown on the root navigator, so its position is worked out
  // against the root overlay, as for the canvas's context menu.
  final overlay =
      Overlay.of(context, rootOverlay: true).context.findRenderObject()!
          as RenderBox;
  final local = overlay.globalToLocal(globalPosition);
  final chosen = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromPoints(local, local),
      Offset.zero & overlay.size,
    ),
    useRootNavigator: true,
    items: <PopupMenuEntry<String>>[
      PopupMenuItem<String>(
        enabled: false,
        child: Text(
          '${fanoutSummaryLabel(summary, l10n)} · '
          '${l10n.schematicFanoutSummaryMenuHeader(summary.count)}',
        ),
      ),
      const PopupMenuDivider(),
      _FanoutSinkList(summary.sinkPortIds),
    ],
  );
  if (chosen == null || !context.mounted) return null;
  goToFanoutSink(ref, laidOut, chosen);
  return chosen;
}

/// Selects the sink pin [sinkPortId] (a cell's pin, or a module port) and
/// brings its cell into view, keeping the traces on show, as a click on the
/// pin would. In a cone view that crossed module boundaries the sink is a
/// drawn pin, and carries its origin (`ConeViewExtent.place`), so it names
/// its real hierarchical path, as a click on it does.
void goToFanoutSink(WidgetRef ref, LaidOutGraph laidOut, String sinkPortId) {
  final cellId = cellIdOfPinId(sinkPortId);
  final SelectedElement element;
  if (cellId == null) {
    final port = laidOut.graph.boundaryPorts
        .where((p) => p.id == sinkPortId)
        .firstOrNull;
    element = SelectedElement.boundaryPort(
      portId: sinkPortId,
      portName: port?.name ?? sinkPortId.substring('port:'.length),
    );
  } else {
    element = SelectedElement.port(
      cellId: cellId,
      portId: sinkPortId,
      portName: sinkPortId.substring(cellId.length + 1),
    );
  }
  ref
      .read(selectedElementProvider.notifier)
      .select(laidOut.cone?.place(element) ?? element);
  ref.read(revealRequestProvider.notifier).request(cellId ?? sinkPortId);
}

/// The text a row shows for [sinkPortId]: a module port by its name, a pin
/// as `<cell>.<pin>`.
String fanoutSinkRowText(String sinkPortId) {
  final cellId = cellIdOfPinId(sinkPortId);
  if (cellId == null) {
    return sinkPortId.startsWith('port:')
        ? sinkPortId.substring('port:'.length)
        : sinkPortId;
  }
  return '$cellId.${sinkPortId.substring(cellId.length + 1)}';
}

/// The rows of a summary box's menu, in a list that builds only the rows on
/// screen.
class _FanoutSinkList extends PopupMenuEntry<String> {
  const _FanoutSinkList(this.sinks);

  final List<String> sinks;

  @override
  double get height =>
      _rowHeight * (sinks.length < _visibleRows ? sinks.length : _visibleRows);

  @override
  bool represents(String? value) => value != null && sinks.contains(value);

  @override
  State<_FanoutSinkList> createState() => _FanoutSinkListState();
}

class _FanoutSinkListState extends State<_FanoutSinkList> {
  @override
  Widget build(BuildContext context) {
    final sinks = widget.sinks;
    return SizedBox(
      height: widget.height,
      width: 320,
      child: ListView.builder(
        itemCount: sinks.length,
        itemExtent: _rowHeight,
        itemBuilder: (context, index) {
          final sink = sinks[index];
          return InkWell(
            onTap: () => Navigator.of(context).pop(sink),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  fanoutSinkRowText(sink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
