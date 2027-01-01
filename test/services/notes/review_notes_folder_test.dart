// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The notes folder beside a design (netcrux#112): the record's bytes, read
// back exactly, and every way a file can fail to be a note, each named with
// its line. The golden files under test/services/notes/golden/ were written
// by hand from the format (docs-site reference/notes-format.md): keys sorted
// at every level, two spaces, LF, one trailing newline; never from the
// encoder.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crux_annotations/crux_annotations_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/domain/models/annotation_target.dart';
import 'package:netcrux/domain/models/structural_witness.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:path/path.dart' as p;

final String _golden = p.join('test', 'services', 'notes', 'golden');

/// The note `an-1798578000000-0.json` holds: every field set.
Annotation richNote() => Annotation(
  id: 'an-1798578000000-0',
  targetKind: AnnotationTargetKind.net,
  targetId: 'e_7_0',
  moduleName: 'top',
  title: 'Carry out',
  body: 'Is the carry used?\n\n- one\n- two',
  author: 'Ada',
  createdAtMillis: 1798578000000, // 2026-12-29T21:00:00.000Z
  updatedAtMillis: 1798578300000, // 2026-12-29T21:05:00.000Z
  hidden: true,
  placement: const CruxCalloutPlacement(labelDx: 12.5, collapsed: true),
  authorId: 'p-2',
  colorArgb: 4282664004,
  sessionLayerId: 'layer-1',
  sessionLayerLabel: 'Review, 29 December 2026',
  witness: StructuralWitness(const <String, String>{
    'driver': 'cell:u_inc.y:inc',
  }),
  replies: const <AnnotationReply>[
    AnnotationReply(
      createdAtMillis: 1798622130250, // 2026-12-30T09:15:30.250Z
      text: 'Checked: the carry is **unused**.',
      author: 'Ben',
    ),
    AnnotationReply(
      createdAtMillis: 1798622130250,
      text: 'Unsigned reply.',
    ),
  ],
  threadResolved: true,
  designFingerprint: '4f1c2e',
);

/// The note `an-1798578000000-1.json` holds: only what is always written.
Annotation plainNote() => const Annotation(
  id: 'an-1798578000000-1',
  targetKind: AnnotationTargetKind.cell,
  targetId: 'q_reg',
  moduleName: 'top',
  body: 'Reset value? (µ)',
  createdAtMillis: 1798578000000,
  updatedAtMillis: 1798578000000,
);

String _goldenText(String id) =>
    File(p.join(_golden, '$id.json')).readAsStringSync();

void main() {
  group('the record', () {
    test('a note with every field is the golden file, byte for byte', () {
      expect(encodeReviewNote(richNote()), _goldenText('an-1798578000000-0'));
    });

    test('a note with only the required fields is its golden file', () {
      expect(encodeReviewNote(plainNote()), _goldenText('an-1798578000000-1'));
    });

    test('reads back exactly, every field', () {
      for (final note in <Annotation>[richNote(), plainNote()]) {
        final read = decodeReviewNote(encodeReviewNote(note));
        expect(read, note);
        expect(read.replies, note.replies);
        expect(read.placement, note.placement);
        expect(encodeReviewNote(read), encodeReviewNote(note));
      }
    });

    test('the golden files read as their notes', () {
      expect(decodeReviewNote(_goldenText('an-1798578000000-0')), richNote());
      expect(decodeReviewNote(_goldenText('an-1798578000000-1')), plainNote());
    });

    test('LF only, one trailing newline, no tab', () {
      final text = encodeReviewNote(richNote());
      expect(text, isNot(contains('\r')));
      expect(text, isNot(contains('\t')));
      expect(text.endsWith('}\n'), isTrue);
      expect(text.endsWith('\n\n'), isFalse);
    });
  });

  group('writing over a file as it was read', () {
    // Written by hand: a later minor version's members (`priority`,
    // `target.path`, a reply's `mood`), times without milliseconds, no
    // `updated`, and `hidden`. 21:00 and 22:00 UTC on 2026-12-29 are
    // 1798578000000 and 1798581600000 ms.
    const read =
        '{"created":"2026-12-29T21:00:00Z","format":"netcrux-note/1",'
        '"hidden":true,"id":"an-1798578000000-1","priority":"high",'
        '"replies":[{"mood":"calm","text":"First",'
        '"time":"2026-12-29T22:00:00Z"}],"resolved":false,'
        '"target":{"id":"q_reg","kind":"cell","module":"top",'
        '"path":"top.q_reg"},"text":"Reset value?","title":"Old"}\n';

    test('keeps what this version does not know and the spelling of what '
        'the note did not change; takes every change', () {
      final note = decodeReviewNote(read);
      expect(note.createdAtMillis, 1798578000000);
      final changed = note.copyWith(
        threadResolved: true,
        hidden: false,
        replies: <AnnotationReply>[
          ...note.replies,
          const AnnotationReply(createdAtMillis: 1798588800000, text: 'Second'),
        ],
      );
      final text = encodeReviewNote(changed, over: read);
      expect(text, encodeReviewNote(decodeReviewNote(text), over: text));
      expect(jsonDecode(text), <String, Object?>{
        'created': '2026-12-29T21:00:00Z',
        'format': 'netcrux-note/1',
        'id': 'an-1798578000000-1',
        'priority': 'high',
        'replies': <Object?>[
          <String, Object?>{
            'mood': 'calm',
            'text': 'First',
            'time': '2026-12-29T22:00:00Z',
          },
          <String, Object?>{
            'text': 'Second',
            'time': '2026-12-30T00:00:00.000Z',
          },
        ],
        'resolved': true,
        'target': <String, Object?>{
          'id': 'q_reg',
          'kind': 'cell',
          'module': 'top',
          'path': 'top.q_reg',
        },
        'text': 'Reset value?',
        'title': 'Old',
        'updated': '2026-12-29T21:00:00.000Z',
      });
      expect(text.endsWith('}\n'), isTrue);
      expect(text, isNot(contains('\r')));
    });

    test('a text that does not read as a note keeps nothing', () {
      expect(
        encodeReviewNote(plainNote(), over: '<<<<<<< HEAD\n'),
        encodeReviewNote(plainNote()),
      );
    });
  });

  group("the tab's change applied over another writer's", () {
    const first = AnnotationReply(
      createdAtMillis: 1798581600000,
      text: 'Theirs',
      author: 'agent',
    );
    const second = AnnotationReply(
      createdAtMillis: 1798588800000,
      text: 'Ours',
    );

    test('replies of both, in order; each side keeps the members it '
        'changed', () {
      final base = plainNote();
      final theirs = base.copyWith(
        title: 'Theirs',
        replies: const <AnnotationReply>[first],
      );
      final ours = base.copyWith(
        threadResolved: true,
        body: 'Ours',
        replies: const <AnnotationReply>[second],
      );
      final merged = mergeReviewNote(base: base, ours: ours, theirs: theirs);
      expect(merged.replies, const <AnnotationReply>[first, second]);
      expect(merged.title, 'Theirs');
      expect(merged.body, 'Ours');
      expect(merged.threadResolved, isTrue);
    });

    test('a reply both have is there once', () {
      final base = plainNote();
      final both = base.copyWith(replies: const <AnnotationReply>[first]);
      final merged = mergeReviewNote(base: base, ours: both, theirs: both);
      expect(merged.replies, const <AnnotationReply>[first]);
    });

    test("with no base the tab's members stand, and their replies are "
        'kept', () {
      final theirs = plainNote().copyWith(
        body: 'Theirs',
        replies: const <AnnotationReply>[first],
      );
      final ours = plainNote().copyWith(body: 'Ours');
      final merged = mergeReviewNote(base: null, ours: ours, theirs: theirs);
      expect(merged.body, 'Ours');
      expect(merged.replies, const <AnnotationReply>[first]);
    });
  });

  group('a file that is not a note is an input error naming its line', () {
    void refused(String text, {int? line, Matcher message = anything}) {
      expect(
        () => decodeReviewNote(text),
        throwsA(
          isA<ReviewNoteFormatException>()
              .having((e) => e.line, 'line', line)
              .having((e) => e.message, 'message', message),
        ),
      );
    }

    String withConflict() {
      final lines = _goldenText('an-1798578000000-1').split('\n');
      // A merge of two edits of `text`, as git leaves it.
      final at = lines.indexWhere((l) => l.contains('"text"'));
      return <String>[
        ...lines.take(at),
        '<<<<<<< HEAD',
        '  "text": "Reset value is 0",',
        '=======',
        '  "text": "Reset value is 1",',
        '>>>>>>> review',
        ...lines.skip(at + 1),
      ].join('\n');
    }

    test('git conflict markers, at the first marker line', () {
      final text = withConflict();
      final expected =
          text.split('\n').indexWhere((l) => l.startsWith('<<<<<<<')) + 1;
      // `"text"` is line 12 of the golden file; the marker takes its place.
      expect(expected, 12, reason: 'counted by hand in the golden file');
      refused(text, line: 12, message: contains('conflict'));
    });

    test('each marker alone is found', () {
      expect(reviewNoteConflictLine('{\n=======\n}'), 2);
      expect(reviewNoteConflictLine('{\n>>>>>>> theirs\n}'), 2);
      expect(reviewNoteConflictLine('<<<<<<< ours\n'), 1);
      // Text inside a JSON string is not at the start of a line.
      expect(reviewNoteConflictLine('{"text": "a\\n======="}\n'), isNull);
      expect(reviewNoteConflictLine(_goldenText('an-1798578000000-0')), isNull);
    });

    test('broken JSON, at its line', () {
      final text = _goldenText('an-1798578000000-1').replaceFirst(
        '"resolved": false,',
        '"resolved": false,,',
      );
      refused(text, line: 6, message: contains('not valid JSON'));
    });

    test('another format', () {
      refused(
        _goldenText(
          'an-1798578000000-1',
        ).replaceFirst('netcrux-note/1', 'netcrux-note/2'),
        message: contains('netcrux-note/2'),
      );
    });

    test('an unknown target kind', () {
      refused(
        _goldenText(
          'an-1798578000000-1',
        ).replaceFirst('"kind": "cell"', '"kind": "wire"'),
        message: contains('wire'),
      );
    });

    test('a bit that does not match the edge id', () {
      refused(
        _goldenText(
          'an-1798578000000-0',
        ).replaceFirst('"bit": 7', '"bit": 8'),
        message: contains('does not match'),
      );
    });

    test('missing required members', () {
      for (final member in <String>['"replies": [],', '"resolved": false,']) {
        refused(
          _goldenText('an-1798578000000-1').replaceFirst(member, ''),
          message: contains('`'),
        );
      }
    });
  });

  group('ids and the folder name', () {
    test("the app's ids name files; others get a stable safe id", () {
      expect(isReviewNoteFileId('an-1798578000000-0'), isTrue);
      expect(isReviewNoteFileId('../x'), isFalse);
      expect(isReviewNoteFileId('a/b'), isFalse);
      expect(isReviewNoteFileId('.hidden'), isFalse);
      expect(isReviewNoteFileId('x.'), isFalse);
      expect(fileSafeReviewNoteId('an-1-0'), 'an-1-0');
      final safe = fileSafeReviewNoteId('a/b');
      expect(safe, matches(RegExp(r'^note-[0-9a-f]{16}$')));
      expect(fileSafeReviewNoteId('a/b'), safe);
      expect(isReviewNoteFileId(safe), isTrue);
    });

    test('the folder is the design file with .netcrux-notes appended', () {
      expect(reviewNotesFolderFor('/w/cpu.f'), '/w/cpu.f.netcrux-notes');
    });

    test('the anchor: one argument, else the first filelist, else the first '
        'source that is not Liberty', () {
      expect(reviewNotesAnchorForArguments(<String>['/w/a.json']), '/w/a.json');
      expect(
        reviewNotesAnchorForArguments(<String>['/w/a.v', '/w/c.f', '/w/d.f']),
        '/w/c.f',
      );
      expect(
        reviewNotesAnchorForArguments(<String>['/w/cells.lib', '/w/a.v']),
        '/w/a.v',
      );
      expect(reviewNotesAnchorForArguments(const <String>[]), isNull);
    });

    test("a tab's anchor: its project file, else its first source", () {
      expect(
        reviewNotesAnchorForTab(
          projectFilePath: '/w/cpu.crux-project',
          sourceFiles: const <String>['/w/a.v'],
        ),
        '/w/cpu.crux-project',
      );
      expect(
        reviewNotesAnchorForTab(
          projectFilePath: null,
          sourceFiles: const <String>['/w/cells.lib', '/w/a.v'],
        ),
        '/w/a.v',
      );
      expect(
        reviewNotesAnchorForTab(
          projectFilePath: null,
          sourceFiles: const <String>[],
        ),
        isNull,
      );
    });

    test('a tab and the command line given the same file agree', () {
      for (final file in <String>['/w/cpu.f', '/w/n.json', '/w/a.v']) {
        expect(
          reviewNotesAnchorForTab(
            projectFilePath: file.endsWith('.f') ? file : null,
            sourceFiles: <String>[file],
          ),
          reviewNotesAnchorForArguments(<String>[file]),
        );
      }
    });
  });

  group('the folder', () {
    late Directory dir;
    late String folder;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('netcrux_notes_');
      folder = p.join(dir.path, 'cpu.v.netcrux-notes');
    });

    tearDown(() => dir.deleteSync(recursive: true));

    test('a missing folder reads as empty and says so', () {
      final reading = readReviewNotesFolder(folder);
      expect(reading.exists, isFalse);
      expect(reading.notes, isEmpty);
      expect(reading.problems, isEmpty);
    });

    test('written notes read back, oldest first, and nothing else is '
        'left behind', () {
      final later = plainNote().copyWith(
        id: 'an-2-0',
        createdAtMillis: 1798578000001,
      );
      writeReviewNote(folder, later);
      final file = writeReviewNote(folder, richNote());
      expect(file, p.join(folder, 'an-1798578000000-0.json'));
      expect(File(file).readAsStringSync(), _goldenText('an-1798578000000-0'));
      final reading = readReviewNotesFolder(folder);
      expect(reading.exists, isTrue);
      expect(reading.notes.map((n) => n.id), <String>[
        'an-1798578000000-0',
        'an-2-0',
      ]);
      expect(
        Directory(folder).listSync().map((e) => p.basename(e.path)).toSet(),
        <String>{'an-1798578000000-0.json', 'an-2-0.json'},
        reason: 'no temporary file is left',
      );
    });

    test('other files, hidden files, folders and links are ignored', () {
      writeReviewNote(folder, plainNote());
      File(p.join(folder, 'README.md')).writeAsStringSync('notes');
      File(p.join(folder, '.x.json')).writeAsStringSync('{');
      Directory(p.join(folder, 'sub.json')).createSync();
      Link(p.join(folder, 'l.json')).createSync(
        p.join(folder, '${plainNote().id}.json'),
      );
      final reading = readReviewNotesFolder(folder);
      expect(reading.notes.map((n) => n.id), <String>[plainNote().id]);
      expect(reading.problems, isEmpty);
    });

    test('an unreadable file is a problem with its line, and the other '
        'notes still read', () {
      writeReviewNote(folder, richNote());
      final bad = File(p.join(folder, 'an-9-0.json'))
        ..writeAsStringSync('{\n  "format": "netcrux-note/1",\n=======\n}\n');
      final reading = readReviewNotesFolder(folder);
      expect(reading.notes.map((n) => n.id), <String>[richNote().id]);
      expect(reading.problems, hasLength(1));
      final problem = reading.problems.single;
      expect(problem.file, bad.path);
      expect(problem.line, 3);
      expect(problem.noteId, 'an-9-0');
      expect(problem.describe(), startsWith('${bad.path}:3: '));
      expect(bad.existsSync(), isTrue, reason: 'never deleted');
    });

    test('a record whose id is not its file name is a problem', () {
      File(
        p.join(folder, 'other.json'),
      ).createSync(recursive: true);
      File(
        p.join(folder, 'other.json'),
      ).writeAsStringSync(encodeReviewNote(plainNote()));
      final reading = readReviewNotesFolder(folder);
      expect(reading.notes, isEmpty);
      expect(reading.problems.single.message, contains('file name'));
    });

    test('an id that cannot name a file is never written', () {
      expect(
        () => writeReviewNote(folder, plainNote().copyWith(id: '../escape')),
        throwsArgumentError,
      );
      expect(Directory(folder).existsSync(), isFalse);
    });

    group('a link planted at the temporary name is never written through', () {
      late Directory outside;
      late String temp;

      setUp(() {
        outside = Directory.systemTemp.createTempSync('netcrux_notes_out_');
        Directory(folder).createSync();
        temp = p.join(folder, '.${plainNote().id}.json.$pid.fixed.tmp');
      });

      tearDown(() => outside.deleteSync(recursive: true));

      String fixed() => 'fixed';

      test('a link to a file that does not exist: nothing created there', () {
        final aim = p.join(outside.path, 'planted.json');
        Link(temp).createSync(aim);
        expect(
          () => writeReviewNote(folder, plainNote(), tempSuffix: fixed),
          throwsA(isA<FileSystemException>()),
        );
        expect(File(aim).existsSync(), isFalse, reason: 'outside the folder');
        expect(Link(temp).existsSync(), isTrue, reason: 'never deleted');
        expect(
          File(reviewNoteFile(folder, plainNote().id)).existsSync(),
          isFalse,
        );
      });

      test('a link to a file that exists: the file is left as it was', () {
        final aim = File(p.join(outside.path, 'planted.json'))
          ..writeAsStringSync('mine');
        Link(temp).createSync(aim.path);
        expect(
          () => writeReviewNote(folder, plainNote(), tempSuffix: fixed),
          throwsA(isA<FileSystemException>()),
        );
        expect(aim.readAsStringSync(), 'mine');
        expect(Link(temp).targetSync(), aim.path, reason: 'never deleted');
      });

      test('the name is not predictable: a link at the old fixed name is '
          'passed by, and the note is written in the folder', () {
        final aim = p.join(outside.path, 'planted.json');
        final old = p.join(folder, '.${plainNote().id}.json.$pid.tmp');
        Link(old).createSync(aim);
        final file = writeReviewNote(folder, plainNote());
        expect(file, reviewNoteFile(folder, plainNote().id));
        expect(File(aim).existsSync(), isFalse);
        expect(
          Directory(folder).listSync().map((e) => p.basename(e.path)).toSet(),
          <String>{p.basename(old), '${plainNote().id}.json'},
          reason: 'the link left alone, no temporary file left',
        );
      });
    });

    test('delete removes only that note', () {
      writeReviewNote(folder, plainNote());
      writeReviewNote(folder, richNote());
      deleteReviewNote(folder, plainNote().id);
      deleteReviewNote(folder, 'absent');
      expect(
        readReviewNotesFolder(folder).notes.map((n) => n.id),
        <String>[richNote().id],
      );
    });
  });

  group('mutation proof (rule 8): the conflict check', () {
    // The oracle tests above, run against a reader whose conflict check never
    // fires: the conflicted file must then not be refused with its line.
    test('a check that never fires lets a conflicted file through to the '
        'JSON parser, which names no conflict', () {
      final lines = _goldenText('an-1798578000000-1').split('\n');
      final at = lines.indexWhere((l) => l.contains('"text"'));
      final conflicted = <String>[
        ...lines.take(at),
        '<<<<<<< HEAD',
        '  "text": "a",',
        '=======',
        '  "text": "b",',
        '>>>>>>> review',
        ...lines.skip(at + 1),
      ].join('\n');
      Object? mutantError;
      try {
        decodeReviewNoteWithConflictCheck(conflicted, (_) => null);
      } on ReviewNoteFormatException catch (e) {
        mutantError = e;
      }
      final e = mutantError! as ReviewNoteFormatException;
      expect(e.message, isNot(contains('conflict')));
      // The real check names the conflict and its line.
      expect(
        () => decodeReviewNote(conflicted),
        throwsA(
          isA<ReviewNoteFormatException>().having(
            (e) => e.message,
            'message',
            contains('conflict'),
          ),
        ),
      );
    });
  });
}
