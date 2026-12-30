// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Inspector's Overlay section: the selected element finds its look by the
// key the resolver files it under (a cell by its id, a pin by `<cell>:<pin>`,
// a module port by `port:<name>`, a wire by its net), and the section shows
// each finding as its localized severity word and message, the label and
// what wrote them, or nothing when a colour is all there is.

import 'package:crux_dock/crux_dock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/features/inspector/widgets/overlay_inspector_section.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

const NetOverlayLook _cellLook = NetOverlayLook(color: 0xff000001);
const NetOverlayLook _pinLook = NetOverlayLook(color: 0xff000002);
const NetOverlayLook _portLook = NetOverlayLook(color: 0xff000003);
const NetOverlayLook _netLook = NetOverlayLook(color: 0xff000004);

// The same id under every key, so a lookup in the wrong map finds a look
// that is not the one asked for rather than nothing.
const NetOverlayScopeMarks _marks = NetOverlayScopeMarks(
  cells: <String, NetOverlayLook>{'u_and': _cellLook, 'port:y': _cellLook},
  pins: <String, NetOverlayLook>{'u_and:Y': _pinLook, 'port:y': _pinLook},
  ports: <String, NetOverlayLook>{'port:y': _portLook, 'u_and:Y': _portLook},
  nets: <int, NetOverlayLook>{4: _netLook},
);

List<(String, String)> _rows(Widget? section) => <(String, String)>[
  for (final row in (section! as CruxInspectorSection).children)
    ((row as CruxInspectorValueRow).label, row.value),
];

void main() {
  group('overlayLookOf', () {
    test('each kind of selection finds its own look', () {
      expect(
        overlayLookOf(_marks, const SelectedElement.cell(cellId: 'u_and')),
        same(_cellLook),
      );
      expect(
        overlayLookOf(
          _marks,
          const SelectedElement.port(
            cellId: 'u_and',
            portId: 'u_and:Y',
            portName: 'Y',
          ),
        ),
        same(_pinLook),
      );
      expect(
        overlayLookOf(
          _marks,
          const SelectedElement.boundaryPort(portId: 'port:y', portName: 'y'),
        ),
        same(_portLook),
      );
      expect(
        overlayLookOf(
          _marks,
          const SelectedElement.wire(edgeId: 'e0', netId: 4),
        ),
        same(_netLook),
      );
    });

    test('an unmarked element, no selection and no marks find nothing', () {
      expect(
        overlayLookOf(_marks, const SelectedElement.cell(cellId: 'u_or')),
        isNull,
      );
      expect(
        overlayLookOf(
          _marks,
          const SelectedElement.wire(edgeId: 'e1', netId: 5),
        ),
        isNull,
      );
      expect(overlayLookOf(_marks, const SelectedElement.none()), isNull);
      expect(
        overlayLookOf(null, const SelectedElement.cell(cellId: 'u_and')),
        isNull,
      );
    });
  });

  group('overlayInspectorSection', () {
    late L10N en;
    late L10N ja;
    setUpAll(() async {
      en = await L10N.delegate.load(const Locale('en'));
      ja = await L10N.delegate.load(const Locale('ja'));
    });

    const look = NetOverlayLook(
      color: 0xffd62728,
      label: 'FSM',
      severity: NetOverlaySeverity.error,
      notes: <NetOverlayNote>[
        NetOverlayNote(
          severity: NetOverlaySeverity.error,
          message: 'not equivalent',
          source: 'eqy',
        ),
        NetOverlayNote(message: 'see the log', source: 'eqy'),
        NetOverlayNote(
          severity: NetOverlaySeverity.warning,
          message: 'latch inferred',
          source: 'lint',
        ),
      ],
    );

    test('a row per finding, then the label and the sources', () {
      final section = overlayInspectorSection(en, look);
      expect(
        (section! as CruxInspectorSection).title,
        en.inspectorOverlayHeader,
      );
      expect(_rows(section), <(String, String)>[
        ('Error', 'not equivalent'),
        ('Finding', 'see the log'),
        ('Warning', 'latch inferred'),
        ('Label', 'FSM'),
        ('From', 'eqy, lint'),
      ]);
    });

    test("the severity word is the locale's", () {
      final rows = _rows(overlayInspectorSection(ja, look));
      expect(rows.first, (ja.overlaySeverityError, 'not equivalent'));
      expect(rows[2].$1, ja.overlaySeverityWarning);
      expect(ja.overlaySeverityError, isNot(en.overlaySeverityError));
    });

    test('a look with only a colour, or no look, shows no section', () {
      expect(overlayInspectorSection(en, _cellLook), isNull);
      expect(
        overlayInspectorSection(
          en,
          const NetOverlayLook(color: 0xff000000, width: 3, fill: 0x40000000),
        ),
        isNull,
      );
      expect(overlayInspectorSection(en, null), isNull);
    });

    test('a label alone is a section of one row', () {
      expect(
        _rows(
          overlayInspectorSection(en, const NetOverlayLook(label: 'CDC')),
        ),
        <(String, String)>[('Label', 'CDC')],
      );
    });
  });
}
