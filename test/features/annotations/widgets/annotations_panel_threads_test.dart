// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Threads in the Annotations panel (netcrux#112): reply signed with the name
// set in Settings, resolve and reopen, hide resolved notes, a note whose
// file does not read shown read-only with its line; open-thread counts in
// the Hierarchy; faded badges once every note on an element is resolved.

import 'package:crux_ide_layout/crux_ide_layout_testing.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/domain/models/annotation_target.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/features/annotations/providers/annotation_drafts_provider.dart';
import 'package:netcrux/features/annotations/providers/annotation_schematic_markers.dart';
import 'package:netcrux/features/annotations/providers/review_notes_sync.dart';
import 'package:netcrux/features/annotations/widgets/annotations_panel.dart';
import 'package:netcrux/features/hierarchy/widgets/hierarchy_tree_row.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/settings/widgets/note_author_name_tile.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:netcrux/services/schematic/schematic_annotation_markers_provider.dart';
import 'package:netcrux/services/session/annotation_state.dart';

String _name = '';

/// The hint under the reply field while no name is set: the exact control,
/// by its Settings path and label.
const String _setNameHint =
    'To sign replies, fill in "Your name on notes" in Settings > General.';

class _Settings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async =>
      const AppSettings.defaults().copyWith(noteAuthorName: _name);

  @override
  Future<void> setNoteAuthorName(String name) async {
    _name = name.trim();
    state = AsyncData(state.value!.copyWith(noteAuthorName: _name));
  }
}

/// A sync that reports one note file as unreadable and touches no disk.
class _Unreadable extends ReviewNotesSync {
  @override
  ReviewNotesSyncState build() => const ReviewNotesSyncState(
    folder: '/w/cpu.v.netcrux-notes',
    active: true,
    problems: <ReviewNoteFileProblem>[
      ReviewNoteFileProblem(
        file: '/w/cpu.v.netcrux-notes/an-2-0.json',
        message: 'git conflict markers; resolve the conflict in this file',
        line: 3,
      ),
    ],
  );
}

Annotation _note(String id, {bool resolved = false}) => Annotation(
  id: id,
  targetKind: AnnotationTargetKind.cell,
  targetId: 'u_$id',
  moduleName: 'top',
  body: 'note $id',
  createdAtMillis: 1,
  updatedAtMillis: 1,
  threadResolved: resolved,
);

Widget _app(
  ProviderContainer container,
  Widget home, {
  Locale locale = const Locale('en'),
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      L10N.delegate,
      cruxMaterialLocalizationsDelegate,
      GlobalWidgetsLocalizations.delegate,
      cruxCupertinoLocalizationsDelegate,
    ],
    supportedLocales: L10N.supportedLocales,
    home: Scaffold(body: home),
  ),
);

void main() {
  late ProviderContainer container;

  setUp(() => _name = '');

  Future<void> pump(
    WidgetTester tester,
    List<Annotation> notes, {
    List<Override> overrides = const <Override>[],
  }) async {
    container = ProviderContainer(
      overrides: <Override>[
        appSettingsProvider.overrideWith(_Settings.new),
        schematicAnnotationMarkersProvider.overrideWith(
          annotationSchematicMarkers,
        ),
        reviewNotesPollIntervalProvider.overrideWithValue(null),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    container.read(annotationStateProvider.notifier).setAnnotations(notes);
    await tester.pumpWidget(_app(container, const AnnotationsPanel()));
    await tester.pumpAndSettle();
  }

  List<Annotation> notes() =>
      container.read(annotationStateProvider).annotations;

  /// Opens row [id]'s "…" menu and chooses [item].
  Future<void> menu(WidgetTester tester, String id, String item) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(ValueKey('annotationRow-$id')),
        matching: find.byIcon(Icons.more_horiz),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('an unanswered note keeps its row as it was; Reply on its menu '
      'opens the thread, and the reply is signed with the name in '
      'Settings', (tester) async {
    _name = 'Ada';
    await pump(tester, <Annotation>[_note('an-1-0')]);
    expect(find.text('No replies'), findsNothing);
    expect(
      find.byKey(const ValueKey('reviewThreadToggle-an-1-0')),
      findsNothing,
    );
    await menu(tester, 'an-1-0', 'Reply');
    expect(
      find.text(_setNameHint),
      findsNothing,
    );
    await tester.enterText(
      find.byKey(const ValueKey('reviewThreadReplyField-an-1-0')),
      'Checked the reset.',
    );
    await tester.tap(
      find.byKey(const ValueKey('reviewThreadReplyButton-an-1-0')),
    );
    await tester.pumpAndSettle();
    final reply = notes().single.replies.single;
    expect(reply.text, 'Checked the reset.');
    expect(reply.author, 'Ada');
    expect(findCruxButton('1 reply'), findsOneWidget);
    expect(find.textContaining('Ada · '), findsOneWidget);
  });

  testWidgets('with no name set a reply is unsigned, and the field says how '
      'to sign', (tester) async {
    await pump(tester, <Annotation>[_note('an-1-0')]);
    await menu(tester, 'an-1-0', 'Reply');
    expect(
      find.text(_setNameHint),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('reviewThreadReplyField-an-1-0')),
      'Anonymous check',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(notes().single.replies.single.author, isNull);
    expect(find.textContaining('Unsigned · '), findsOneWidget);
  });

  testWidgets('Resolve and Reopen, from the menu and the thread, and Hide '
      'Resolved', (tester) async {
    await pump(tester, <Annotation>[_note('an-1-0'), _note('an-2-0')]);
    await menu(tester, 'an-1-0', 'Resolve');
    expect(notes().first.threadResolved, isTrue);
    expect(
      find.byKey(const ValueKey('annotationResolved-an-1-0')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(AnnotationsPanel.hideResolvedKey));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('annotationRow-an-1-0')), findsNothing);
    expect(find.byKey(const ValueKey('annotationRow-an-2-0')), findsOneWidget);

    await tester.tap(find.byKey(AnnotationsPanel.hideResolvedKey));
    await tester.pumpAndSettle();
    await menu(tester, 'an-1-0', 'Reply');
    expect(find.text('Reopen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reviewThreadResolve-an-1-0')));
    await tester.pumpAndSettle();
    expect(notes().first.threadResolved, isFalse);
  });

  testWidgets('a note whose file does not read: named with its line, no reply '
      'or resolve', (tester) async {
    await pump(
      tester,
      <Annotation>[_note('an-1-0'), _note('an-2-0')],
      overrides: <Override>[
        reviewNotesSyncProvider.overrideWith(_Unreadable.new),
      ],
    );
    expect(
      find.textContaining('/w/cpu.v.netcrux-notes/an-2-0.json:3: git conflict'),
      findsOneWidget,
    );
    expect(find.text('Kept in cpu.v.netcrux-notes'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('annotationRow-an-2-0')),
        matching: find.byIcon(Icons.more_horiz),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reply'), findsNothing);
    expect(find.text('Resolve'), findsNothing);
    expect(find.text('Delete Annotation'), findsOneWidget);
  });

  testWidgets('a thread renders in the CJK locales', (tester) async {
    final answered = _note('an-1-0', resolved: true).copyWith(
      replies: const <AnnotationReply>[
        AnnotationReply(createdAtMillis: 1, text: 'ok', author: 'Ada'),
      ],
    );
    for (final (locale, resolved) in const <(Locale, String)>[
      (Locale('zh', 'CN'), '已解决'),
      (Locale('zh'), '已解决'),
      (Locale('ja'), '解決済み'),
      (Locale('ko'), '해결됨'),
    ]) {
      container = ProviderContainer(
        overrides: <Override>[
          appSettingsProvider.overrideWith(_Settings.new),
          reviewNotesPollIntervalProvider.overrideWithValue(null),
        ],
      );
      await container.read(appSettingsProvider.future);
      container.read(annotationStateProvider.notifier).setAnnotations(
        <Annotation>[answered],
      );
      await tester.pumpWidget(
        _app(container, const AnnotationsPanel(), locale: locale),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$locale');
      expect(find.text(resolved), findsOneWidget, reason: '$locale');
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('a reply request from a callout opens the thread and focuses '
      'the field', (tester) async {
    await pump(tester, <Annotation>[_note('an-1-0')]);
    container.read(reviewReplyFocusRequestProvider.notifier).request('an-1-0');
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('reviewThreadReplyField-an-1-0'));
    expect(field, findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.descendant(of: field, matching: find.byType(TextField)),
          )
          .focusNode!
          .hasFocus,
      isTrue,
    );
    expect(container.read(reviewReplyFocusRequestProvider), isNull);
  });

  testWidgets('a new note is signed with the name in Settings, never the '
      "system's", (tester) async {
    _name = 'Ada';
    await pump(tester, const <Annotation>[]);
    final key = container
        .read(annotationDraftsProvider.notifier)
        .startNew(
          kind: AnnotationTargetKind.cell,
          targetId: 'u_x',
          moduleName: 'top',
        );
    expect(container.read(annotationDraftsProvider)[key]!.author, 'Ada');
  });

  testWidgets('Settings, General: Your name on notes stores the name', (
    tester,
  ) async {
    container = ProviderContainer(
      overrides: <Override>[appSettingsProvider.overrideWith(_Settings.new)],
    );
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    await tester.pumpWidget(
      _app(container, const NoteAuthorNameTile(initialName: '')),
    );
    expect(find.text('Your name on notes'), findsOneWidget);
    await tester.enterText(find.byKey(NoteAuthorNameTile.fieldKey), ' Ben ');
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).value!.noteAuthorName, 'Ben');
  });

  testWidgets('the Hierarchy row counts open notes, in words for a screen '
      'reader', (tester) async {
    final handle = tester.ensureSemantics();
    container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _app(
        container,
        HierarchyTreeRow(
          node: const HierarchyNode(path: <String>[], moduleName: 'top'),
          depth: 0,
          isExpanded: false,
          isSelected: false,
          hasChildren: false,
          cellCount: 3,
          instanceName: 'top',
          moduleName: 'top',
          onTap: () {},
          openNotes: 2,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('hierarchyOpenNotes')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('2 open notes')), findsOneWidget);
    handle.dispose();
  });

  test('a badge fades only when every note on its element is resolved', () {
    const given = <SchematicAnnotationMarker>[
      SchematicAnnotationMarker(
        kind: AnnotationTargetKind.cell,
        targetId: 'u_a',
        annotationIds: <String>['1'],
        resolvedCount: 1,
      ),
      SchematicAnnotationMarker(
        kind: AnnotationTargetKind.cell,
        targetId: 'u_a',
        annotationIds: <String>['2'],
      ),
      SchematicAnnotationMarker(
        kind: AnnotationTargetKind.cell,
        targetId: 'u_b',
        annotationIds: <String>['3'],
        resolvedCount: 1,
      ),
    ];
    final markers = SchematicAnnotationMarkers.from(given);
    expect(markers.cells['u_a']!.allResolved, isFalse);
    expect(markers.cells['u_b']!.allResolved, isTrue);
  });
}
