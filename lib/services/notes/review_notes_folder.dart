// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// A design's review notes kept beside it, for version control: the folder
/// `<design file>.netcrux-notes/`, one `<id>.json` record per note.
///
/// Flutter-free: the headless `notes` and `add-note` commands and the app
/// read and write the same bytes through this file. The format is
/// `docs-site/docs/reference/notes-format.md`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:crux_annotations/crux_annotations_core.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/domain/models/annotation_target.dart';
import 'package:netcrux/domain/models/project/netcrux_project.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/structural_witness.dart';
import 'package:path/path.dart' as p;

/// What is appended to the design file's name to name its notes folder.
const String kReviewNotesFolderSuffix = '.netcrux-notes';

/// The `format` member of every note record.
const String kReviewNoteFormat = 'netcrux-note/1';

/// The notes folder of the design opened from [anchor].
String reviewNotesFolderFor(String anchor) =>
    '$anchor$kReviewNotesFolderSuffix';

/// The file of note [id] in [folder].
String reviewNoteFile(String folder, String id) => p.join(folder, '$id.json');

/// The file a design given on the command line as [design] (absolute paths)
/// is opened from, which names its notes folder: the one argument when there
/// is one; else the first `.f` filelist; else the first file that is not a
/// Liberty library. Null when there is none.
String? reviewNotesAnchorForArguments(List<String> design) {
  if (design.isEmpty) return null;
  if (design.length == 1) return design.single;
  for (final file in design) {
    if (file.toLowerCase().endsWith('.f')) return file;
  }
  for (final file in design) {
    if (!NetcruxProject.isLibertyPath(file)) return file;
  }
  return null;
}

/// The file a tab is opened from, which names its notes folder: the
/// project, manifest or filelist it was opened from ([projectFilePath]),
/// else its first source that is not a Liberty library. Null when there is
/// none (an empty tab).
String? reviewNotesAnchorForTab({
  required String? projectFilePath,
  required List<String> sourceFiles,
}) {
  if (projectFilePath != null && projectFilePath.isNotEmpty) {
    return projectFilePath;
  }
  for (final file in sourceFiles) {
    if (!NetcruxProject.isLibertyPath(file)) return file;
  }
  return null;
}

final RegExp _fileId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');

/// Whether [id] can name a note file: a letter or digit, then letters,
/// digits, `.`, `_` or `-`, at most 128 characters in all.
bool isReviewNoteFileId(String id) => _fileId.hasMatch(id) && !id.endsWith('.');

/// [id] when it can name a file, else `note-` and the first 16 hex digits of
/// its SHA-256: the same id always becomes the same file name.
String fileSafeReviewNoteId(String id) => isReviewNoteFileId(id)
    ? id
    : 'note-${sha256.convert(utf8.encode(id)).toString().substring(0, 16)}';

/// A note record that could not be read, and the line it went wrong on.
@immutable
class ReviewNoteFormatException implements Exception {
  /// A problem saying [message], at 1-based [line] when one is known.
  const ReviewNoteFormatException(this.message, {this.line});

  /// What is wrong, in a sentence fragment.
  final String message;

  /// The 1-based line, or null for the whole file.
  final int? line;

  @override
  String toString() => line == null ? message : 'line $line: $message';
}

/// The 1-based line of the first git conflict marker in [text], or null when
/// there is none: a line that starts with `<<<<<<< `, is `=======` alone, or
/// starts with `>>>>>>> ` (a bare `<<<<<<<` or `>>>>>>>` counts too).
int? reviewNoteConflictLine(String text) {
  final lines = const LineSplitter().convert(text);
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line == '=======' ||
        line == '<<<<<<<' ||
        line == '>>>>>>>' ||
        line.startsWith('<<<<<<< ') ||
        line.startsWith('>>>>>>> ')) {
      return i + 1;
    }
  }
  return null;
}

// ── encoding ────────────────────────────────────────────────────────────────

String _time(int millis) =>
    DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toIso8601String();

/// [value] with every map's keys sorted, at every level.
Object? _sorted(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return <String, Object?>{for (final k in keys) k: _sorted(value[k])};
  }
  if (value is List) return <Object?>[for (final v in value) _sorted(v)];
  return value;
}

/// The record of [note] as a JSON map, before sorting.
Map<String, Object?> reviewNoteRecord(Annotation note) {
  final bit = note.targetKind == AnnotationTargetKind.net
      ? netIdOfEdgeId(note.targetId)
      : null;
  final placement = <String, Object?>{};
  note.placement.writeInto(placement);
  final session = <String, Object?>{
    if (note.authorId != null) 'authorId': note.authorId,
    if (note.colorArgb != null) 'color': note.colorArgb,
    if (note.sessionLayerId != null) 'layer': note.sessionLayerId,
    if (note.sessionLayerLabel != null) 'layerLabel': note.sessionLayerLabel,
  };
  final fingerprint = note.designFingerprint;
  return <String, Object?>{
    if (note.author != null) 'author': note.author,
    if (placement.isNotEmpty) 'callout': placement,
    'created': _time(note.createdAtMillis),
    if (fingerprint != null)
      'fingerprint': <String, Object?>{
        'scheme': kReviewNoteFingerprintScheme,
        'value': fingerprint,
      },
    'format': kReviewNoteFormat,
    if (note.hidden) 'hidden': true,
    'id': note.id,
    'replies': <Object?>[
      for (final r in note.replies)
        <String, Object?>{
          if (r.author != null) 'author': r.author,
          'text': r.text,
          'time': _time(r.createdAtMillis),
        },
    ],
    'resolved': note.threadResolved,
    if (session.isNotEmpty) 'session': session,
    'target': <String, Object?>{
      'bit': ?bit,
      'id': note.targetId,
      'kind': note.targetKind.name,
      if (note.moduleName != null) 'module': note.moduleName,
    },
    'text': note.body,
    if (note.title != null) 'title': note.title,
    'updated': _time(note.updatedAtMillis),
    if (note.witness != null) 'witness': note.witness!.toJson(),
  };
}

/// The fingerprint scheme a note's `fingerprint` names: the one every
/// NetCrux document's `design.fingerprint` uses.
const String kReviewNoteFingerprintScheme = 'netcrux-design-sha256/1';

/// The bytes of [note]'s file: UTF-8 JSON, keys sorted at every level, two
/// spaces of indent, LF line ends and one trailing newline. The same note
/// always gives the same text.
///
/// [over] is the text of the file this note replaces, when there is one.
/// Then what this version does not write is kept as it was read: a member
/// it does not know (a later minor addition to `netcrux-note/1`, or another
/// tool's), at any level, and the value of every member the note did not
/// change, so an untouched reply or time keeps its exact spelling. A text
/// that does not read as a note keeps nothing.
String encodeReviewNote(Annotation note, {String? over}) {
  Object? record = reviewNoteRecord(note);
  if (over != null) record = _keepingWhatWasRead(record, over);
  return '${const JsonEncoder.withIndent('  ').convert(_sorted(record))}\n';
}

String _canonicalJson(Object? value) => jsonEncode(_sorted(value));

bool _same(Object? a, Object? b) => _canonicalJson(a) == _canonicalJson(b);

/// [record] merged with the record read from [over] (see [encodeReviewNote]).
Object? _keepingWhatWasRead(Object? record, String over) {
  final Object? raw;
  final Annotation read;
  try {
    raw = jsonDecode(over);
    read = decodeReviewNote(over);
  } on FormatException {
    return record;
  } on ReviewNoteFormatException {
    return record;
  }
  // What this version makes of the file it read: a member of the file that
  // is not here is one it does not know.
  final understood = jsonDecode(_canonicalJson(reviewNoteRecord(read)));
  return _keep(record, understood, raw);
}

/// [fresh] (the value to write), given [understood] (this version's reading
/// of the value in the file) and [raw] (the value as the file spells it).
Object? _keep(Object? fresh, Object? understood, Object? raw) {
  if (_same(fresh, understood)) return raw;
  if (fresh is Map<String, Object?> &&
      understood is Map<String, Object?> &&
      raw is Map<String, Object?>) {
    return <String, Object?>{
      for (final entry in fresh.entries)
        entry.key: raw.containsKey(entry.key)
            ? _keep(entry.value, understood[entry.key], raw[entry.key])
            : entry.value,
      for (final entry in raw.entries)
        if (!fresh.containsKey(entry.key) && !understood.containsKey(entry.key))
          entry.key: entry.value,
    };
  }
  if (fresh is List<Object?> &&
      understood is List<Object?> &&
      raw is List<Object?>) {
    return <Object?>[
      for (var i = 0; i < fresh.length; i++)
        if (i < understood.length && i < raw.length)
          _keep(fresh[i], understood[i], raw[i])
        else
          fresh[i],
    ];
  }
  return fresh;
}

/// [ours] (a note as the app changed it from [base], the version it last
/// read) applied to [theirs] (the version now on disk, written by someone
/// else since): every member [ours] changed from [base] takes [ours]'
/// value, every other member [theirs]'; replies, which are only ever
/// appended, are [theirs]' followed by each of [ours]' that [theirs] does
/// not have. With no [base] every member [ours] has is taken as changed.
Annotation mergeReviewNote({
  required Annotation? base,
  required Annotation ours,
  required Annotation theirs,
}) {
  final b = base == null ? const <String, Object?>{} : reviewNoteRecord(base);
  final o = reviewNoteRecord(ours);
  final t = reviewNoteRecord(theirs);
  final merged = <String, Object?>{};
  for (final key in <String>{...o.keys, ...t.keys}) {
    if (key == 'replies') continue;
    final changed = !_same(o[key], b[key]);
    final value = changed ? o[key] : t[key];
    if (value != null) merged[key] = value;
  }
  final replies = List<Object?>.of(t['replies']! as List<Object?>);
  for (final reply in o['replies']! as List<Object?>) {
    if (!replies.any((r) => _same(r, reply))) replies.add(reply);
  }
  merged['replies'] = replies;
  try {
    return decodeReviewNote(
      '${const JsonEncoder.withIndent('  ').convert(_sorted(merged))}\n',
    );
  } on ReviewNoteFormatException {
    // Members taken from two valid notes make a valid note; should they not,
    // ours stands, with every reply of both.
    final ourReplies = ours.replies.toList();
    return ours.copyWith(
      replies: <AnnotationReply>[
        ...theirs.replies,
        for (final r in ourReplies)
          if (!theirs.replies.contains(r)) r,
      ],
    );
  }
}

// ── decoding ────────────────────────────────────────────────────────────────

int _lineOf(String text, int? offset) {
  if (offset == null) return 1;
  var line = 1;
  final end = offset.clamp(0, text.length);
  for (var i = 0; i < end; i++) {
    if (text.codeUnitAt(i) == 0x0A) line++;
  }
  return line;
}

int _millis(Object? raw, String member) {
  if (raw is! String) {
    throw ReviewNoteFormatException('`$member` is not a time');
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    throw ReviewNoteFormatException('`$member` is not an ISO-8601 time');
  }
  return parsed.millisecondsSinceEpoch;
}

String? _optionalString(Map<String, Object?> json, String member) {
  final raw = json[member];
  if (raw == null) return null;
  if (raw is! String) {
    throw ReviewNoteFormatException('`$member` is not text');
  }
  return raw.isEmpty ? null : raw;
}

/// Reads one note record. Throws a [ReviewNoteFormatException] naming the
/// line for git conflict markers or broken JSON, and the member for a record
/// that is not a note of format [kReviewNoteFormat].
Annotation decodeReviewNote(String text) =>
    decodeReviewNoteWithConflictCheck(text, reviewNoteConflictLine);

/// [decodeReviewNote] with the conflict-marker check [conflictLine] given:
/// the seam the mutation proof replaces with a check that never fires.
@visibleForTesting
Annotation decodeReviewNoteWithConflictCheck(
  String text,
  int? Function(String text) conflictLine,
) {
  final conflict = conflictLine(text);
  if (conflict != null) {
    throw ReviewNoteFormatException(
      'git conflict markers; resolve the conflict in this file',
      line: conflict,
    );
  }
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (e) {
    throw ReviewNoteFormatException(
      'not valid JSON (${e.message})',
      line: _lineOf(text, e.offset),
    );
  }
  if (json is! Map<String, Object?>) {
    throw const ReviewNoteFormatException('not a JSON object', line: 1);
  }
  final format = json['format'];
  if (format != kReviewNoteFormat) {
    throw ReviewNoteFormatException(
      format is String
          ? 'format `$format` is not $kReviewNoteFormat'
          : '`format` is missing',
    );
  }
  final id = json['id'];
  if (id is! String || !isReviewNoteFileId(id)) {
    throw const ReviewNoteFormatException('`id` is missing or not a file name');
  }
  final target = json['target'];
  if (target is! Map<String, Object?>) {
    throw const ReviewNoteFormatException('`target` is missing');
  }
  final kind = annotationTargetKindFromName(target['kind']);
  if (kind == null) {
    throw ReviewNoteFormatException(
      '`target.kind` `${target['kind']}` is not cell, port, boundaryPort, '
      'net or scope',
    );
  }
  final targetId = target['id'];
  if (targetId is! String || targetId.isEmpty) {
    throw const ReviewNoteFormatException('`target.id` is missing');
  }
  final bit = target['bit'];
  if (bit != null) {
    if (kind != AnnotationTargetKind.net || bit is! int) {
      throw const ReviewNoteFormatException(
        '`target.bit` belongs to a net, as a whole number',
      );
    }
    if (netIdOfEdgeId(targetId) != bit) {
      throw ReviewNoteFormatException(
        '`target.bit` $bit does not match `target.id` `$targetId`',
      );
    }
  }
  final module = target['module'];
  if (module != null && module is! String) {
    throw const ReviewNoteFormatException('`target.module` is not text');
  }
  final body = json['text'];
  if (body is! String) {
    throw const ReviewNoteFormatException('`text` is missing');
  }
  final resolved = json['resolved'];
  if (resolved is! bool) {
    throw const ReviewNoteFormatException('`resolved` is not true or false');
  }
  final rawReplies = json['replies'];
  if (rawReplies is! List<Object?>) {
    throw const ReviewNoteFormatException('`replies` is not a list');
  }
  final replies = <AnnotationReply>[];
  for (var i = 0; i < rawReplies.length; i++) {
    final r = rawReplies[i];
    if (r is! Map<String, Object?>) {
      throw ReviewNoteFormatException('`replies[$i]` is not an object');
    }
    final replyText = r['text'];
    if (replyText is! String || replyText.trim().isEmpty) {
      throw ReviewNoteFormatException('`replies[$i].text` is empty');
    }
    replies.add(
      AnnotationReply(
        author: _optionalString(r, 'author'),
        createdAtMillis: _millis(r['time'], 'replies[$i].time'),
        text: replyText,
      ),
    );
  }
  String? fingerprint;
  final rawFingerprint = json['fingerprint'];
  if (rawFingerprint != null) {
    if (rawFingerprint is! Map<String, Object?> ||
        rawFingerprint['value'] is! String) {
      throw const ReviewNoteFormatException('`fingerprint` is malformed');
    }
    // A fingerprint of another scheme is not comparable; it is dropped, as a
    // note written before fingerprints were recorded has none.
    if (rawFingerprint['scheme'] == kReviewNoteFingerprintScheme) {
      fingerprint = rawFingerprint['value']! as String;
    }
  }
  final callout = json['callout'];
  final session = json['session'];
  if (callout != null && callout is! Map<String, Object?>) {
    throw const ReviewNoteFormatException('`callout` is not an object');
  }
  if (session != null && session is! Map<String, Object?>) {
    throw const ReviewNoteFormatException('`session` is not an object');
  }
  final sessionMap = (session as Map<String, Object?>?) ?? const {};
  final color = sessionMap['color'];
  final rawWitness = json['witness'];
  final witness = StructuralWitness.fromJson(rawWitness);
  if (rawWitness != null && witness == null) {
    throw const ReviewNoteFormatException('`witness` is malformed');
  }
  final created = _millis(json['created'], 'created');
  return Annotation(
    id: id,
    targetKind: kind,
    targetId: targetId,
    moduleName: module is String && module.isNotEmpty ? module : null,
    title: normalizeAnnotationTitle(_optionalString(json, 'title')),
    body: body,
    author: _optionalString(json, 'author'),
    createdAtMillis: created,
    updatedAtMillis: json.containsKey('updated')
        ? _millis(json['updated'], 'updated')
        : created,
    hidden: json['hidden'] == true,
    placement: CruxCalloutPlacement.fromJson(
      (callout as Map<String, Object?>?) ?? const <String, Object?>{},
    ),
    authorId: _optionalString(sessionMap, 'authorId'),
    colorArgb: color is int ? color : null,
    sessionLayerId: _optionalString(sessionMap, 'layer'),
    sessionLayerLabel: _optionalString(sessionMap, 'layerLabel'),
    witness: witness,
    replies: List<AnnotationReply>.unmodifiable(replies),
    threadResolved: resolved,
    designFingerprint: fingerprint,
  );
}

// ── the folder ──────────────────────────────────────────────────────────────

/// A note file in a notes folder that could not be read.
@immutable
class ReviewNoteFileProblem {
  /// A problem with [file], at [line] when known.
  const ReviewNoteFileProblem({
    required this.file,
    required this.message,
    this.line,
  });

  /// The absolute path of the file.
  final String file;

  /// What is wrong.
  final String message;

  /// The 1-based line, or null.
  final int? line;

  /// The note id the file name says, which a reply or a resolve would
  /// overwrite.
  String get noteId => p.basenameWithoutExtension(file);

  /// `<file>:<line>: <message>`, or `<file>: <message>`.
  String describe() =>
      line == null ? '$file: $message' : '$file:$line: $message';

  @override
  bool operator ==(Object other) =>
      other is ReviewNoteFileProblem &&
      other.file == file &&
      other.message == message &&
      other.line == line;

  @override
  int get hashCode => Object.hash(file, message, line);

  @override
  String toString() => describe();
}

/// What reading a notes folder found.
@immutable
class ReviewNotesReading {
  /// A reading of [folder].
  const ReviewNotesReading({
    required this.folder,
    required this.exists,
    required this.notes,
    required this.problems,
    required this.texts,
  });

  /// The folder read.
  final String folder;

  /// Whether it exists.
  final bool exists;

  /// The notes read, oldest first (by creation time, then id).
  final List<Annotation> notes;

  /// The files that could not be read, by file name.
  final List<ReviewNoteFileProblem> problems;

  /// Each file's text as read, by note id, for skipping a write that would
  /// change nothing.
  final Map<String, String> texts;
}

/// Reads every `*.json` file directly in [folder] (other files, hidden files
/// and subfolders are ignored). A missing folder reads as empty, with
/// [ReviewNotesReading.exists] false. A file that does not read, or whose
/// record id is not its file name, is a problem, never a note.
ReviewNotesReading readReviewNotesFolder(String folder) {
  final dir = Directory(folder);
  if (!dir.existsSync()) {
    return ReviewNotesReading(
      folder: folder,
      exists: false,
      notes: const <Annotation>[],
      problems: const <ReviewNoteFileProblem>[],
      texts: const <String, String>{},
    );
  }
  final files =
      dir
          .listSync(followLinks: false)
          .whereType<File>()
          .where(
            (f) =>
                f.path.endsWith('.json') && !p.basename(f.path).startsWith('.'),
          )
          .map((f) => f.path)
          .toList()
        ..sort();
  final notes = <Annotation>[];
  final problems = <ReviewNoteFileProblem>[];
  final texts = <String, String>{};
  for (final file in files) {
    final String text;
    try {
      text = File(file).readAsStringSync();
    } on FileSystemException catch (e) {
      problems.add(
        ReviewNoteFileProblem(file: file, message: 'unreadable: ${e.message}'),
      );
      continue;
    } on FormatException {
      problems.add(
        ReviewNoteFileProblem(file: file, message: 'not UTF-8 text'),
      );
      continue;
    }
    try {
      final note = decodeReviewNote(text);
      final named = p.basenameWithoutExtension(file);
      if (note.id != named) {
        problems.add(
          ReviewNoteFileProblem(
            file: file,
            message:
                'the record is note `${note.id}`, the file name says '
                '`$named`',
          ),
        );
        continue;
      }
      notes.add(note);
      texts[note.id] = text;
    } on ReviewNoteFormatException catch (e) {
      problems.add(
        ReviewNoteFileProblem(file: file, message: e.message, line: e.line),
      );
    }
  }
  notes.sort(compareReviewNotes);
  return ReviewNotesReading(
    folder: folder,
    exists: true,
    notes: List<Annotation>.unmodifiable(notes),
    problems: List<ReviewNoteFileProblem>.unmodifiable(problems),
    texts: Map<String, String>.unmodifiable(texts),
  );
}

/// Oldest first; equal times by id, so the order is total.
int compareReviewNotes(Annotation a, Annotation b) {
  final byTime = a.createdAtMillis.compareTo(b.createdAtMillis);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// Writes [note] into [folder] (created when missing) as
/// [encodeReviewNote]'s bytes: to a temporary file in the same folder, then
/// renamed over `<id>.json`, so a reader never sees half a note. [over] is
/// the text of the file it replaces, as read, whose members this version
/// does not know are kept ([encodeReviewNote]). Returns the file written.
/// Throws an [ArgumentError] for an id that cannot name a file and a
/// [FileSystemException] when the write fails.
///
/// The temporary file is `.<id>.json.<pid>.<16 random hex digits>.tmp`,
/// created exclusively before anything is written to it: when anything is
/// already at that name, a symbolic link planted there included (one whose
/// target is missing too), the write fails and nothing is written through
/// it, and what is there is left alone. The rename replaces a link at
/// `<id>.json` and never writes through it. [tempSuffix] replaces the random
/// digits, for tests that plant something at the name.
String writeReviewNote(
  String folder,
  Annotation note, {
  String? over,
  String Function()? tempSuffix,
}) {
  if (!isReviewNoteFileId(note.id)) {
    throw ArgumentError.value(note.id, 'note.id', 'not a file name');
  }
  Directory(folder).createSync(recursive: true);
  final target = reviewNoteFile(folder, note.id);
  final suffix = (tempSuffix ?? _randomTempSuffix)();
  // Throws PathExistsException (a FileSystemException) when anything is at
  // the name; that file is not ours, so it is never deleted.
  final temp = File(p.join(folder, '.${note.id}.json.$pid.$suffix.tmp'))
    ..createSync(exclusive: true);
  try {
    temp
      ..writeAsStringSync(encodeReviewNote(note, over: over), flush: true)
      ..renameSync(target);
  } on FileSystemException {
    // Ours: created above. Deleting a link deletes the link, never its
    // target.
    try {
      temp.deleteSync();
    } on FileSystemException {
      // Already gone (renamed, or removed by someone else).
    }
    rethrow;
  }
  return target;
}

String _randomTempSuffix() {
  final random = Random.secure();
  return <String>[
    for (var i = 0; i < 8; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Deletes note [id]'s file from [folder]; nothing when it is not there.
void deleteReviewNote(String folder, String id) {
  final file = File(reviewNoteFile(folder, id));
  if (file.existsSync()) file.deleteSync();
}
