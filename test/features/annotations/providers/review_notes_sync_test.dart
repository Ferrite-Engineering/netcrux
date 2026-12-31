// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A tab's notes folder (netcrux#112): moving notes from the session into the
// folder and back, a session opened on a design whose folder exists, threads
// written as they change, a change on disk read back through the folder
// watch, and a file with git conflict markers never overwritten.

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/domain/models/annotation_target.dart';
import 'package:netcrux/domain/models/project/netcrux_project.dart';
import 'package:netcrux/features/annotations/providers/review_notes_sync.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/services/notes/review_note_threads.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:netcrux/services/session/annotation_state.dart';
import 'package:netcrux/services/session/annotation_store_provider.dart';
import 'package:netcrux/services/session/in_session_annotation_store.dart';
import 'package:path/path.dart' as p;

Annotation _note(
  String id, {
  String body = 'x',
  int at = 1,
  String module = 'top',
  bool resolved = false,
}) => Annotation(
  id: id,
  targetKind: AnnotationTargetKind.cell,
  targetId: 'u_$id',
  moduleName: module,
  body: body,
  createdAtMillis: at,
  updatedAtMillis: at,
  threadResolved: resolved,
);

/// The tab payload's project file, as Save Project As sets it.
class _ProjectFile extends Notifier<String?> {
  @override
  String? build() => null;

  /// The tab's project file.
  String? get projectFile => state;
  set projectFile(String? path) => state = path;
}

final _projectFileProvider = NotifierProvider<_ProjectFile, String?>(
  _ProjectFile.new,
);

String _read(String file) => File(file).readAsStringSync();

void main() {
  late Directory dir;
  late String design;
  late String folder;
  late StreamController<FileSystemEvent> watch;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('netcrux_notes_sync_');
    design = p.join(dir.path, 'cpu.v');
    File(design).writeAsStringSync('module top; endmodule\n');
    folder = '$design.netcrux-notes';
    watch = StreamController<FileSystemEvent>.broadcast();
  });

  tearDown(() async {
    await watch.close();
    dir.deleteSync(recursive: true);
  });

  ProviderContainer tab({List<Annotation> notes = const <Annotation>[]}) {
    final container = ProviderContainer(
      overrides: <Override>[
        annotationStoreProvider.overrideWith(InSessionAnnotationStore.new),
        annotationSnapshotProvider.overrideWith(
          (ref) => ref.watch(annotationStateProvider),
        ),
        reviewNotesWatchFactoryProvider.overrideWithValue((_) => watch.stream),
        reviewNotesPollIntervalProvider.overrideWithValue(null),
        // The tab's project file, which Save Project As sets; else, as in
        // the app, the first source names the folder.
        reviewNotesAnchorProvider.overrideWith(
          (ref) =>
              ref.watch(_projectFileProvider) ??
              reviewNotesAnchorForTab(
                projectFilePath: null,
                sourceFiles: ref.watch(currentProjectProvider).sourceFiles,
              ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(currentProjectProvider.notifier)
        .setProject(NetcruxProject.create(sourceFiles: <String>[design]));
    container.read(annotationStateProvider.notifier).setAnnotations(notes);
    container.listen(reviewNotesSyncProvider, (_, _) {});
    return container;
  }

  Set<String> filesInFolder() => Directory(folder).existsSync()
      ? Directory(folder).listSync().map((e) => p.basename(e.path)).toSet()
      : <String>{};

  test('a design without a folder keeps its notes in the session, as '
      'before', () async {
    final t = tab(notes: <Annotation>[_note('an-1-0')]);
    await pumpEventQueue();
    final sync = t.read(reviewNotesSyncProvider);
    expect(sync.active, isFalse);
    expect(sync.folder, folder);
    expect(Directory(folder).existsSync(), isFalse);
  });

  group('session to folder and back', () {
    test('Keep Notes in a Folder writes every note, one file each, and the '
        'tab then writes each change', () async {
      final t = tab(
        notes: <Annotation>[_note('an-1-0'), _note('an-2-0', at: 2)],
      );
      await pumpEventQueue();
      expect(t.read(reviewNotesSyncProvider.notifier).moveToFolder(), isTrue);
      expect(t.read(reviewNotesSyncProvider).active, isTrue);
      expect(filesInFolder(), <String>{'an-1-0.json', 'an-2-0.json'});
      expect(
        File(p.join(folder, 'an-1-0.json')).readAsStringSync(),
        encodeReviewNote(_note('an-1-0')),
      );

      t
          .read(annotationStoreProvider)
          .updateAnnotation(
            _note('an-1-0', body: 'edited'),
          );
      expect(
        decodeReviewNote(
          File(p.join(folder, 'an-1-0.json')).readAsStringSync(),
        ).body,
        'edited',
      );
      t.read(annotationStoreProvider).addAnnotation(_note('an-3-0', at: 3));
      expect(filesInFolder(), contains('an-3-0.json'));
    });

    test(
      'a deleted note loses its file; replacing the notes deletes none',
      () async {
        final t = tab(
          notes: <Annotation>[_note('an-1-0'), _note('an-2-0', at: 2)],
        );
        await pumpEventQueue();
        t.read(reviewNotesSyncProvider.notifier).moveToFolder();
        t.read(annotationStoreProvider).removeAnnotation('an-1-0');
        expect(filesInFolder(), <String>{'an-2-0.json'});
        t.read(annotationStoreProvider).clear();
        expect(filesInFolder(), <String>{'an-2-0.json'});
      },
    );

    test('Keep Notes in the Session keeps the notes, removes the files and '
        'the folder', () async {
      final t = tab(notes: <Annotation>[_note('an-1-0')]);
      await pumpEventQueue();
      final sync = t.read(reviewNotesSyncProvider.notifier)..moveToFolder();
      expect(sync.moveToSession(), isTrue);
      expect(Directory(folder).existsSync(), isFalse);
      expect(t.read(reviewNotesSyncProvider).active, isFalse);
      expect(
        t.read(annotationStateProvider).annotations.map((n) => n.id),
        <String>['an-1-0'],
      );
    });

    test('a session note whose id cannot name a file gets a stable safe '
        'one', () async {
      final t = tab(notes: <Annotation>[_note('a/b')]);
      await pumpEventQueue();
      t.read(reviewNotesSyncProvider.notifier).moveToFolder();
      final safe = fileSafeReviewNoteId('a/b');
      expect(filesInFolder(), <String>{'$safe.json'});
      expect(t.read(annotationStateProvider).annotations.single.id, safe);
    });
  });

  group('a design whose folder exists', () {
    test('opens in folder mode with the folder notes', () async {
      writeReviewNote(folder, _note('an-1-0', body: 'from git'));
      final t = tab();
      await pumpEventQueue();
      expect(t.read(reviewNotesSyncProvider).active, isTrue);
      expect(
        t.read(annotationStateProvider).annotations.single.body,
        'from git',
      );
    });

    test('a session opened on it: the folder wins for an id both have, the '
        "session's other notes are written in, nothing is deleted", () async {
      writeReviewNote(folder, _note('an-1-0', body: 'folder'));
      writeReviewNote(folder, _note('an-9-0', body: 'only in folder', at: 9));
      final t = tab();
      await pumpEventQueue();
      t.read(reviewNotesSyncProvider.notifier).loadSessionNotes(<Annotation>[
        _note('an-1-0', body: 'session'),
        _note('an-2-0', body: 'only in session', at: 2),
      ]);
      final notes = t.read(annotationStateProvider).annotations;
      expect(notes.map((n) => (n.id, n.body)), <(String, String)>[
        ('an-1-0', 'folder'),
        ('an-2-0', 'only in session'),
        ('an-9-0', 'only in folder'),
      ]);
      expect(filesInFolder(), <String>{
        'an-1-0.json',
        'an-2-0.json',
        'an-9-0.json',
      });
      expect(
        decodeReviewNote(
          File(p.join(folder, 'an-1-0.json')).readAsStringSync(),
        ).body,
        'folder',
      );
    });
  });

  group('threads', () {
    test('a reply and a resolve are written to the note file', () async {
      final t = tab(notes: <Annotation>[_note('an-1-0')]);
      await pumpEventQueue();
      t.read(reviewNotesSyncProvider.notifier).moveToFolder();
      expect(
        addReviewNoteReply(
          t,
          'an-1-0',
          'Looks fine',
          author: 'Ben',
          clock: () => DateTime.utc(2026, 12, 30),
        ),
        isTrue,
      );
      expect(setReviewNoteResolved(t, 'an-1-0', resolved: true), isTrue);
      final saved = decodeReviewNote(
        File(p.join(folder, 'an-1-0.json')).readAsStringSync(),
      );
      expect(saved.replies.single.text, 'Looks fine');
      expect(saved.replies.single.author, 'Ben');
      expect(saved.threadResolved, isTrue);
      expect(setReviewNoteResolved(t, 'an-1-0', resolved: false), isTrue);
      expect(
        t.read(annotationStateProvider).annotations.single.isOpenThread,
        isTrue,
      );
    });

    test(
      'an empty reply, or one to a note that is not there, is not added',
      () {
        final t = tab(notes: <Annotation>[_note('an-1-0')]);
        expect(addReviewNoteReply(t, 'an-1-0', '  ', author: null), isFalse);
        expect(addReviewNoteReply(t, 'nope', 'x', author: null), isFalse);
        expect(addReviewNoteReply(t, 'an-1-0', 'x', author: '  '), isTrue);
        expect(
          t
              .read(annotationStateProvider)
              .annotations
              .single
              .replies
              .single
              .author,
          isNull,
          reason: 'a blank name is unsigned',
        );
      },
    );

    test('open threads are counted per module for the Hierarchy', () {
      expect(
        openReviewNotesByModule(<Annotation>[
          _note('a', module: 'alu'),
          _note('b', module: 'alu'),
          _note('c', module: 'alu', resolved: true),
          _note('d', module: 'fifo'),
          const Annotation(
            id: 's',
            targetKind: AnnotationTargetKind.scope,
            targetId: 'top.u_alu',
            body: 'scope',
            createdAtMillis: 1,
            updatedAtMillis: 1,
          ),
        ]),
        <String, int>{'alu': 2, 'fifo': 1},
      );
    });
  });

  group('a change on disk', () {
    test('is read back through the folder watch', () async {
      writeReviewNote(folder, _note('an-1-0', body: 'before'));
      final t = tab();
      await pumpEventQueue();
      // A teammate's edit arrives with a pull.
      writeReviewNote(folder, _note('an-1-0', body: 'after'));
      writeReviewNote(folder, _note('an-2-0', body: 'new', at: 2));
      watch.add(FileSystemModifyEvent(folder, true, true));
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(
        t.read(annotationStateProvider).annotations.map((n) => n.body),
        <String>['after', 'new'],
      );
    });

    test('git conflict markers: the note keeps its last good version, is '
        'named with its line, and is never written over', () async {
      writeReviewNote(folder, _note('an-1-0', body: 'good'));
      final t = tab();
      await pumpEventQueue();
      const conflicted =
          '{\n<<<<<<< HEAD\n  "text": "ours"\n=======\n  "text": "theirs"\n'
          '>>>>>>> review\n}\n';
      final file = File(p.join(folder, 'an-1-0.json'))
        ..writeAsStringSync(conflicted);
      t.read(reviewNotesSyncProvider.notifier).reload();
      final sync = t.read(reviewNotesSyncProvider);
      expect(sync.problems.single.line, 2);
      expect(sync.readOnlyIds, <String>{'an-1-0'});
      expect(
        t.read(annotationStateProvider).annotations.single.body,
        'good',
        reason: 'never lost',
      );
      // Nothing the tab does writes over it.
      expect(addReviewNoteReply(t, 'an-1-0', 'x', author: null), isFalse);
      expect(setReviewNoteResolved(t, 'an-1-0', resolved: true), isFalse);
      t
          .read(annotationStoreProvider)
          .updateAnnotation(
            _note('an-1-0', body: 'edited anyway'),
          );
      t.read(annotationStoreProvider).removeAnnotation('an-1-0');
      expect(file.readAsStringSync(), conflicted);
      // And the folder is not given up while it holds such a file.
      expect(t.read(reviewNotesSyncProvider.notifier).moveToSession(), isFalse);
      expect(file.existsSync(), isTrue);
    });

    test('the folder deleted: the notes stay, kept in the session', () async {
      writeReviewNote(folder, _note('an-1-0'));
      final t = tab();
      await pumpEventQueue();
      Directory(folder).deleteSync(recursive: true);
      t.read(reviewNotesSyncProvider.notifier).reload();
      final sync = t.read(reviewNotesSyncProvider);
      expect(sync.active, isFalse);
      expect(sync.folderRemoved, isTrue);
      expect(t.read(annotationStateProvider).annotations, hasLength(1));
    });
  });

  group('another writer', () {
    test('a reply written behind the tab, before the watch says so, is kept '
        'when the tab then resolves the note', () async {
      writeReviewNote(folder, _note('an-1-0', body: 'question'));
      final t = tab();
      await pumpEventQueue();
      final file = p.join(folder, 'an-1-0.json');
      // An agent's `add-note --reply-to an-1-0`; no watch event yet.
      final theirs = decodeReviewNote(_read(file));
      writeReviewNote(
        folder,
        theirs.copyWith(
          replies: const <AnnotationReply>[
            AnnotationReply(createdAtMillis: 5, text: 'From the agent'),
          ],
        ),
        over: _read(file),
      );
      expect(setReviewNoteResolved(t, 'an-1-0', resolved: true), isTrue);
      final saved = decodeReviewNote(_read(file));
      expect(saved.replies.map((r) => r.text), <String>['From the agent']);
      expect(saved.threadResolved, isTrue);
      expect(saved.body, 'question');
      final shown = t.read(annotationStateProvider).annotations.single;
      expect(shown.replies.map((r) => r.text), <String>['From the agent']);
      expect(shown.threadResolved, isTrue);
    });

    test(
      "an edit and a reply in the tab over a teammate's reply and edit "
      'from a pull: both replies stay, each side keeps what it changed',
      () async {
        writeReviewNote(folder, _note('an-1-0', body: 'question'));
        final t = tab();
        await pumpEventQueue();
        final file = p.join(folder, 'an-1-0.json');
        final base = decodeReviewNote(_read(file));
        writeReviewNote(
          folder,
          base.copyWith(
            title: 'Reset value',
            replies: const <AnnotationReply>[
              AnnotationReply(
                createdAtMillis: 5,
                text: 'Teammate',
                author: 'B',
              ),
            ],
          ),
          over: _read(file),
        );
        addReviewNoteReply(
          t,
          'an-1-0',
          'Mine',
          author: 'A',
          clock: () => DateTime.fromMillisecondsSinceEpoch(9, isUtc: true),
        );
        final saved = decodeReviewNote(_read(file));
        expect(saved.replies.map((r) => r.text), <String>['Teammate', 'Mine']);
        expect(saved.title, 'Reset value', reason: 'the teammate changed it');
        t
            .read(annotationStoreProvider)
            .updateAnnotation(
              t
                  .read(annotationStateProvider)
                  .annotations
                  .single
                  .copyWith(body: 'edited here'),
            );
        final again = decodeReviewNote(_read(file));
        expect(again.body, 'edited here');
        expect(again.replies.map((r) => r.text), <String>['Teammate', 'Mine']);
      },
    );

    test('a note file spelled differently is left alone when another note '
        'changes, and keeps the members this version does not know when its '
        'own note changes', () async {
      // CRLF, four-space indent, unsorted keys and a member from a later
      // minor version, as another tool or a Windows checkout may leave it.
      final record =
          jsonDecode(encodeReviewNote(_note('an-1-0', body: 'by hand')))
              as Map<String, Object?>;
      record['priority'] = 'high';
      final odd = const JsonEncoder.withIndent(
        '    ',
      ).convert(record).replaceAll('\n', '\r\n');
      Directory(folder).createSync(recursive: true);
      final file = p.join(folder, 'an-1-0.json');
      File(file).writeAsStringSync(odd);
      writeReviewNote(folder, _note('an-2-0', at: 2));
      final t = tab();
      await pumpEventQueue();
      expect(t.read(annotationStateProvider).annotations, hasLength(2));

      t
          .read(annotationStoreProvider)
          .updateAnnotation(_note('an-2-0', body: 'edited', at: 2));
      expect(_read(file), odd, reason: 'a note nobody touched is not written');

      addReviewNoteReply(t, 'an-1-0', 'Agreed', author: null);
      final written = jsonDecode(_read(file)) as Map<String, Object?>;
      expect(written['priority'], 'high');
      expect(decodeReviewNote(_read(file)).replies.single.text, 'Agreed');
      expect(_read(file), isNot(contains('\r')));
    });
  });

  group('the design saved under a new name', () {
    test("Save Project As in folder mode: the notes go to the new name's "
        'folder and stay listed; the old folder keeps its copy', () async {
      final t = tab(
        notes: <Annotation>[_note('an-1-0'), _note('an-2-0', at: 2)],
      );
      await pumpEventQueue();
      t.read(reviewNotesSyncProvider.notifier).moveToFolder();
      final project = p.join(dir.path, 'cpu.netcrux-project');
      final moved = '$project.netcrux-notes';
      t.read(_projectFileProvider.notifier).projectFile = project;
      t.read(reviewNotesAnchorProvider);
      await pumpEventQueue();
      final sync = t.read(reviewNotesSyncProvider);
      expect(sync.folder, moved);
      expect(sync.active, isTrue);
      expect(sync.copiedFrom, folder);
      expect(
        t.read(annotationStateProvider).annotations.map((n) => n.id),
        <String>['an-1-0', 'an-2-0'],
      );
      Set<String> namesIn(String f) =>
          Directory(f).listSync().map((e) => p.basename(e.path)).toSet();
      expect(namesIn(moved), <String>{'an-1-0.json', 'an-2-0.json'});
      expect(filesInFolder(), <String>{'an-1-0.json', 'an-2-0.json'});
      // Notes from now on go to the new folder.
      t.read(annotationStoreProvider).addAnnotation(_note('an-3-0', at: 3));
      expect(namesIn(moved), contains('an-3-0.json'));
      expect(filesInFolder(), isNot(contains('an-3-0.json')));
    });

    test("another design opened in the tab: the first design's notes never "
        "go into the other's folder", () async {
      final other = p.join(dir.path, 'alu.v');
      File(other).writeAsStringSync('module alu; endmodule\n');
      final otherFolder = '$other.netcrux-notes';
      writeReviewNote(otherFolder, _note('an-9-0', body: 'alu note', at: 9));
      final t = tab(notes: <Annotation>[_note('an-1-0')]);
      await pumpEventQueue();
      t.read(reviewNotesSyncProvider.notifier).moveToFolder();
      t
          .read(currentProjectProvider.notifier)
          .setProject(NetcruxProject.create(sourceFiles: <String>[other]));
      t.read(reviewNotesAnchorProvider);
      await pumpEventQueue();
      expect(
        t.read(annotationStateProvider).annotations.map((n) => n.id),
        <String>['an-9-0'],
      );
      expect(
        Directory(otherFolder).listSync().map((e) => p.basename(e.path)),
        <String>['an-9-0.json'],
      );
      expect(t.read(reviewNotesSyncProvider).copiedFrom, isNull);
    });
  });

  test(
    'a note that cannot be written stays listed through a reload, the state '
    'names its file, and it is written once the folder can be',
    () async {
      final t = tab(notes: <Annotation>[_note('an-1-0')]);
      await pumpEventQueue();
      t.read(reviewNotesSyncProvider.notifier).moveToFolder();
      Process.runSync('chmod', <String>['555', folder]);
      addTearDown(() => Process.runSync('chmod', <String>['755', folder]));
      final probe = File(p.join(folder, '.probe'));
      try {
        probe
          ..writeAsStringSync('x')
          ..deleteSync();
        // A user who can write a read-only folder (root): nothing to prove.
        return;
      } on FileSystemException {
        // As expected.
      }
      t.read(annotationStoreProvider).addAnnotation(_note('an-2-0', at: 2));
      final failed = t.read(reviewNotesSyncProvider).writeFailures;
      expect(failed.map((f) => f.file), <String>[
        p.join(folder, 'an-2-0.json'),
      ]);
      expect(
        t.read(annotationStateProvider).annotations.map((n) => n.id),
        <String>['an-1-0', 'an-2-0'],
      );
      t.read(reviewNotesSyncProvider.notifier).reload();
      expect(
        t.read(annotationStateProvider).annotations.map((n) => n.id),
        <String>['an-1-0', 'an-2-0'],
        reason: "the unwritten note is the tab's until it is written",
      );
      expect(t.read(reviewNotesSyncProvider).writeFailures, hasLength(1));

      Process.runSync('chmod', <String>['755', folder]);
      addReviewNoteReply(t, 'an-1-0', 'Next change', author: null);
      expect(File(p.join(folder, 'an-2-0.json')).existsSync(), isTrue);
      expect(t.read(reviewNotesSyncProvider).writeFailures, isEmpty);
    },
    skip: Platform.isWindows ? 'POSIX permissions' : false,
  );

  test('the folder state is the newest of the folder and its note files', () {
    writeReviewNote(folder, _note('an-1-0'));
    final file = File(p.join(folder, 'an-1-0.json'))
      ..setLastModifiedSync(DateTime.utc(2030));
    expect(
      reviewNotesFolderState(folder).modified,
      file.statSync().modified,
    );
  });
}
