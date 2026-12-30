// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_dock/crux_dock.dart';
import 'package:crux_material/crux_material.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// How the overlay files mark [element] on the scope shown, or null when
/// they do not: a cell by its id, a pin by its `<cell>:<pin>` id, a module
/// port by its `port:<name>` id, a wire by the bit it carries.
NetOverlayLook? overlayLookOf(
  NetOverlayScopeMarks? marks,
  SelectedElement element,
) {
  if (marks == null) return null;
  return switch (element) {
    SelectedElementCell(:final cellId) => marks.cells[cellId],
    SelectedElementPort(:final portId) => marks.pins[portId],
    SelectedElementBoundaryPort(:final portId) => marks.ports[portId],
    SelectedElementWire(:final netId) => marks.nets[netId],
    SelectedElementNone() => null,
  };
}

/// The word for [severity] in the Inspector's Overlay section.
String overlaySeverityWord(L10N l10n, NetOverlaySeverity? severity) =>
    switch (severity) {
      NetOverlaySeverity.error => l10n.overlaySeverityError,
      NetOverlaySeverity.warning => l10n.overlaySeverityWarning,
      NetOverlaySeverity.info => l10n.overlaySeverityInfo,
      null => l10n.overlayFinding,
    };

/// The Inspector's Overlay section for an element the overlay files mark:
/// each finding as its severity and message, the label, and what wrote
/// them. Null when the element carries no finding and no label (a colour
/// alone says nothing to read).
Widget? overlayInspectorSection(L10N l10n, NetOverlayLook? look) {
  if (look == null) return null;
  final sources = <String>{
    for (final note in look.notes) ?note.source,
  };
  final rows = <Widget>[
    for (final note in look.notes)
      CruxInspectorValueRow(
        label: overlaySeverityWord(l10n, note.severity),
        value: note.message ?? '',
      ),
    if (look.label case final label?)
      CruxInspectorValueRow(label: l10n.inspectorOverlayLabel, value: label),
    if (sources.isNotEmpty)
      CruxInspectorValueRow(
        label: l10n.inspectorOverlaySource,
        value: sources.join(', '),
      ),
  ];
  if (rows.isEmpty) return null;
  return CruxInspectorSection(
    title: l10n.inspectorOverlayHeader,
    children: rows,
  );
}
