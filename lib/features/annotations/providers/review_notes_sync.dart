// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crux_file_watcher/crux_file_watcher.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/interfaces/annotation_store.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/domain/models/project/netcrux_project.dart';
import 'package:netcrux/features/project/providers/current_project_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:netcrux/services/session/annotation_deletions.dart';
import 'package:netcrux/services/session/annotation_state.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';
import 'package:path/path.dart' as p;

/// The file this tab's design was opened from, which names its notes folder
/// ([reviewNotesAnchorForTab]): the project, manifest or filelist in the
/// tab's payload, else its first source. Null for an empty tab.
///
/// Per tab: re-bound in `netcruxTabOverridesFactory`.
final reviewNotesAnchorProvider = Provider<String?>(
  reviewNotesAnchorOf,
  name: 'reviewNotesAnchorProvider',
);

/// Body of [reviewNotesAnchorProvider], which the per-tab override list
/// binds again.
String? reviewNotesAnchorOf(Ref ref) {
  final project = ref.watch(currentProjectProvider);
  String? projectFile;
  try {
    final tabId = ref.watch(tabIdProvider);
    final ws = ref.watch(netcruxWorkspaceProvider).asData?.value;
    if (ws != null) {
      for (final t in ws.tabs) {
        if (t.id == tabId) projectFile = t.payload.projectFilePath;
      }
    }
  } on Object {
    // Outside a tab (a test harness): the sources alone name the folder.
    projectFile = null;
  }
  return reviewNotesAnchorForTab(
    projectFilePath: projectFile,
    sourceFiles: project.sourceFiles,
  );
}

/// The review-note fingerprint of the design this tab shows
/// ([netDesignFingerprintForApp]): the value `netcrux add-note` stamps and
/// `netcrux notes` compares for the same files, defines and manifest-declared
/// top, whatever `--top` is given, so a note written here and one written by
/// `add-note` compare. Computed again whenever the design is read again (a
/// source edit reloads it). Null while it is computed, for an empty tab, and
/// when a file cannot be read.
///
/// Per tab: re-bound in `netcruxTabOverridesFactory`.
final reviewNoteDesignFingerprintProvider = FutureProvider<String?>(
  reviewNoteDesignFingerprintOf,
  name: 'reviewNoteDesignFingerprintProvider',
);

/// Body of [reviewNoteDesignFingerprintProvider], which the per-tab override
/// list binds again.
Future<String?> reviewNoteDesignFingerprintOf(Ref ref) {
  final project = ref.watch(currentProjectProvider);
  final anchor = ref.watch(reviewNotesAnchorProvider);
  if (anchor == null || kIsWeb) return Future<String?>.value();
  // A reload of the design (a source edited on disk) reads the files again;
  // so does this.
  ref.watch(loadedNetlistProvider);
  final sources = List<String>.of(project.sourceFiles);
  final defines = Map<String, String>.of(project.defines);
  return Isolate.run(
    () => netDesignFingerprintForApp(
      anchor: anchor,
      sources: sources,
      defines: defines,
    ),
  );
}

/// The platform watch the notes folder's [FileWatcherService] uses; null
/// for a watch of the folder itself. Tests stand in a fake.
final reviewNotesWatchFactoryProvider = Provider<WatchFactory?>(
  (_) => null,
  name: 'reviewNotesWatchFactoryProvider',
);

/// How often the notes folder is also read for a change the platform watch
/// did not report; null turns the backstop off (widget tests).
final reviewNotesPollIntervalProvider = Provider<Duration?>(
  (_) => const Duration(seconds: 2),
  name: 'reviewNotesPollIntervalProvider',
);

/// The folder watch: the folder itself, not its parent, so a note file
/// added, edited or removed inside it is heard.
Stream<FileSystemEvent> _watchFolder(String folder) =>
    Directory(folder).watch();

/// The state [FileWatcherService] compares to decide a change happened: the
/// newest of the folder and its `*.json` files. A file added or removed
/// changes the folder's time; a file edited in place changes its own.
FileStat reviewNotesFolderState(String folder) {
  var newest = FileStat.statSync(folder);
  final dir = Directory(folder);
  if (newest.type == FileSystemEntityType.notFound) return newest;
  try {
    for (final e in dir.listSync(followLinks: false)) {
      if (e is! File || !e.path.endsWith('.json')) continue;
      final stat = e.statSync();
      if (stat.modified.isAfter(newest.modified)) newest = stat;
    }
  } on FileSystemException {
    return newest;
  }
  return newest;
}

/// What a tab's notes folder is doing.
@immutable
class ReviewNotesSyncState {
  /// A state.
  const ReviewNotesSyncState({
    this.folder,
    this.active = false,
    this.problems = const <ReviewNoteFileProblem>[],
    this.folderRemoved = false,
    this.writeFailures = const <ReviewNoteFileProblem>[],
    this.copiedFrom,
  });

  /// The folder this tab's design names, whether or not it exists; null for
  /// an empty tab.
  final String? folder;

  /// Whether the tab keeps its notes in [folder] (it exists).
  final bool active;

  /// The note files of [folder] that do not read, each with its line.
  final List<ReviewNoteFileProblem> problems;

  /// Set when the folder was deleted while in use: the notes stay on screen,
  /// kept in the session from then on.
  final bool folderRemoved;

  /// The note files that could not be written, each with why. Their notes
  /// stay on screen, kept by the tab, and are written again with the next
  /// change; nothing reads them back from disk until then.
  final List<ReviewNoteFileProblem> writeFailures;

  /// Set when the design's file was saved under a new name (Save Project
  /// As) while its notes were kept in a folder: the folder the notes were
  /// copied from, which keeps its copy. [folder] is where they are now.
  final String? copiedFrom;

  /// The ids of notes whose file does not read: read-only until fixed.
  Set<String> get readOnlyIds => <String>{for (final p in problems) p.noteId};

  /// This state with [writeFailures] replaced.
  ReviewNotesSyncState withWriteFailures(List<ReviewNoteFileProblem> failed) =>
      ReviewNotesSyncState(
        folder: folder,
        active: active,
        problems: problems,
        folderRemoved: folderRemoved,
        writeFailures: failed,
        copiedFrom: copiedFrom,
      );

  @override
  bool operator ==(Object other) =>
      other is ReviewNotesSyncState &&
      other.folder == folder &&
      other.active == active &&
      other.folderRemoved == folderRemoved &&
      other.copiedFrom == copiedFrom &&
      listEquals(other.problems, problems) &&
      listEquals(other.writeFailures, writeFailures);

  @override
  int get hashCode => Object.hash(
    folder,
    active,
    folderRemoved,
    copiedFrom,
    Object.hashAll(problems),
    Object.hashAll(writeFailures),
  );
}

/// A tab's notes folder: whether the tab keeps its notes there, and keeping
/// the folder and the tab's notes the same in both directions.
///
/// - The folder's existence is the choice (design R-netcrux-112-4).
/// - A note the tab adds or changes is written as its own file; a note the
///   user deletes ([noteDeleted]) loses its file. Nothing else deletes a
///   file: replacing the tab's notes (a session opened) never does.
/// - A change on disk re-reads the folder; a file that does not read keeps
///   the note's last good version on screen and makes it read-only, so the
///   other side of a conflict is never overwritten.
///
/// Per tab: re-bound in `netcruxTabOverridesFactory`.
final reviewNotesSyncProvider =
    NotifierProvider<ReviewNotesSync, ReviewNotesSyncState>(
      ReviewNotesSync.new,
      name: 'reviewNotesSyncProvider',
    );

/// Notifier behind [reviewNotesSyncProvider].
class ReviewNotesSync extends Notifier<ReviewNotesSyncState> {
  FileWatcherService? _watcher;
  StreamSubscription<FileWatchEvent>? _events;
  StreamSubscription<FileWatchStopped>? _stops;

  /// Each note file's text as this tab last read or wrote it, by id: what is
  /// on disk as far as the tab knows. A file whose text differs was written
  /// by someone else since.
  final Map<String, String> _read = <String, String>{};

  /// Each note as this tab last read or wrote it, by id: the version a
  /// change made on screen is a change from.
  final Map<String, Annotation> _base = <String, Annotation>{};

  /// [encodeReviewNote] of each [_base] note: a note on screen whose
  /// encoding differs was changed in this tab and is written; any other is
  /// left alone, however its file is spelled.
  final Map<String, String> _baseText = <String, String>{};

  /// The notes whose last write failed, by id, with why: the tab keeps them
  /// until a write succeeds.
  final Map<String, ReviewNoteFileProblem> _failed =
      <String, ReviewNoteFileProblem>{};

  /// The file the folder was last chosen for, and the design's sources then:
  /// a new file with the same sources is the same design saved under a new
  /// name.
  String? _anchor;
  List<String> _sourcesAtAnchor = const <String>[];

  /// True while this notifier itself replaces the tab's notes, so the store
  /// listener does not write them straight back.
  bool _applying = false;

  @override
  ReviewNotesSyncState build() {
    _anchor = ref.read(reviewNotesAnchorProvider);
    _sourcesAtAnchor = ref.read(currentProjectProvider).sourceFiles;
    ref
      ..listen<String?>(reviewNotesAnchorProvider, (_, next) => _retarget(next))
      ..listen<NetcruxProject>(currentProjectProvider, (_, next) {
        // Sources changed under the same file: they are what the file names
        // from now on. (A new file is _retarget's, which compares.)
        if (ref.read(reviewNotesAnchorProvider) == _anchor) {
          _sourcesAtAnchor = next.sourceFiles;
        }
      })
      ..listen<AnnotationSnapshot>(
        annotationStateProvider,
        (_, next) => _onNotesChanged(next.annotations),
      )
      ..listen<AnnotationDeletion?>(annotationDeletionsProvider, (_, next) {
        if (next != null) noteDeleted(next.id);
      })
      ..onDispose(_stopWatching);
    final anchor = ref.read(reviewNotesAnchorProvider);
    final folder = anchor == null ? null : reviewNotesFolderFor(anchor);
    if (folder != null && !kIsWeb && Directory(folder).existsSync()) {
      // Activation reads and may write the tab's notes, which a provider may
      // not do while it builds: just after.
      scheduleMicrotask(() {
        if (!ref.mounted) return;
        if (state.folder == folder && !state.active) {
          _activate(folder, merge: _notes);
        }
      });
    }
    return ReviewNotesSyncState(folder: folder);
  }

  List<Annotation> get _notes => ref.read(annotationStateProvider).annotations;

  void _setNotes(List<Annotation> notes) {
    _applying = true;
    try {
      ref.read(annotationStateProvider.notifier).setAnnotations(notes);
    } finally {
      _applying = false;
    }
  }

  void _retarget(String? anchor) {
    final sources = ref.read(currentProjectProvider).sourceFiles;
    final sameDesign = listEquals(_sourcesAtAnchor, sources);
    _anchor = anchor;
    _sourcesAtAnchor = sources;
    final folder = anchor == null ? null : reviewNotesFolderFor(anchor);
    if (folder == state.folder && (state.active || folder == null)) return;
    final wasActive = state.active;
    final from = state.folder;
    // The notes on screen go with the design only while it is the same
    // design: another design's notes never go into this one's folder.
    final carried = !wasActive || sameDesign ? _notes : const <Annotation>[];
    final copiedFrom = wasActive && sameDesign ? from : null;
    _stopWatching();
    _forgetDisk();
    if (folder != null && !kIsWeb && Directory(folder).existsSync()) {
      _activate(folder, merge: carried, copiedFrom: copiedFrom);
      return;
    }
    if (folder != null && !kIsWeb && copiedFrom != null) {
      // The same design under a new file name (Save Project As): its notes
      // go to the folder the new name names. The old folder keeps its copy.
      try {
        Directory(folder).createSync(recursive: true);
        _activate(folder, merge: carried, copiedFrom: copiedFrom);
        return;
      } on FileSystemException catch (e) {
        // The notes stay on screen, kept in the session.
        debugPrint('netcrux: could not create $folder: $e');
        state = ReviewNotesSyncState(folder: folder);
        return;
      }
    }
    if (wasActive) {
      // The tab moved off a design whose notes live in its folder; they are
      // still there on disk.
      _setNotes(const <Annotation>[]);
    }
    state = ReviewNotesSyncState(folder: folder);
  }

  void _forgetDisk() {
    _read.clear();
    _base.clear();
    _baseText.clear();
    _failed.clear();
  }

  /// Takes [reading]'s notes as what is on disk.
  void _remember(ReviewNotesReading reading) {
    _read.clear();
    _base.clear();
    _baseText.clear();
    for (final note in reading.notes) {
      _read[note.id] = reading.texts[note.id]!;
      _base[note.id] = note;
      _baseText[note.id] = encodeReviewNote(note);
    }
  }

  List<ReviewNoteFileProblem> get _failures =>
      _failed.values.toList()..sort((a, b) => a.file.compareTo(b.file));

  /// Reads [folder], takes its notes, and writes in each note of [merge]
  /// whose id the folder does not have: the folder's version wins.
  void _activate(
    String folder, {
    required List<Annotation> merge,
    String? copiedFrom,
  }) {
    final reading = readReviewNotesFolder(folder);
    _forgetDisk();
    _remember(reading);
    final byId = <String, Annotation>{for (final n in reading.notes) n.id: n};
    final unreadable = <String>{for (final p in reading.problems) p.noteId};
    for (final n in merge) {
      final id = fileSafeReviewNoteId(n.id);
      if (byId.containsKey(id) || unreadable.contains(id)) continue;
      final note = id == n.id ? n : n.copyWith(id: id);
      _write(folder, note);
      byId[id] = note;
    }
    final notes = byId.values.toList()..sort(compareReviewNotes);
    _setNotes(notes);
    state = ReviewNotesSyncState(
      folder: folder,
      active: true,
      problems: reading.problems,
      writeFailures: _failures,
      copiedFrom: copiedFrom,
    );
    _startWatching(folder);
  }

  /// Writes [note] over its file as last read, keeping what this version
  /// does not write. A failure is recorded, never only logged: the note
  /// stays the tab's and the panel names the file.
  void _write(String folder, Annotation note) {
    final over = _read[note.id];
    try {
      writeReviewNote(folder, note, over: over);
    } on Object catch (e) {
      _failed[note.id] = ReviewNoteFileProblem(
        file: reviewNoteFile(folder, note.id),
        message: e is FileSystemException
            ? (e.osError?.message ?? e.message)
            : '$e',
      );
      return;
    }
    _read[note.id] = encodeReviewNote(note, over: over);
    _base[note.id] = note;
    _baseText[note.id] = encodeReviewNote(note);
    _failed.remove(note.id);
  }

  void _publishFailures() {
    final failures = _failures;
    if (!listEquals(failures, state.writeFailures)) {
      state = state.withWriteFailures(failures);
    }
  }

  /// Whether note [id]'s file is not what this tab last read or wrote.
  bool _changedOnDisk(String folder, String id) {
    final file = File(reviewNoteFile(folder, id));
    final String? now;
    try {
      now = file.existsSync() ? file.readAsStringSync() : null;
    } on Object {
      return true;
    }
    return now != _read[id];
  }

  void _onNotesChanged(List<Annotation> notes) {
    if (_applying || !state.active) return;
    final folder = state.folder!;
    final readOnly = state.readOnlyIds;
    final renamed = <Annotation>[];
    final changed = <Annotation>[];
    for (final note in notes) {
      if (readOnly.contains(note.id)) continue;
      if (!isReviewNoteFileId(note.id)) {
        renamed.add(note);
        continue;
      }
      if (!_failed.containsKey(note.id) &&
          _baseText[note.id] == encodeReviewNote(note)) {
        continue;
      }
      changed.add(note);
    }
    if (renamed.isNotEmpty) {
      // A note whose id cannot name a file (one a session brought) takes a
      // stable safe id; the change that makes comes back here and is
      // written like any other.
      final next = <Annotation>[
        for (final n in notes)
          if (renamed.contains(n))
            n.copyWith(id: fileSafeReviewNoteId(n.id))
          else
            n,
      ];
      ref.read(annotationStateProvider.notifier).setAnnotations(next);
      return;
    }
    if (changed.isEmpty) return;
    if (changed.any((n) => _changedOnDisk(folder, n.id))) {
      _applyOverOutsideChange(folder, changed);
    } else {
      for (final n in changed) {
        _write(folder, n);
      }
    }
    _publishFailures();
  }

  /// The tab changed [changed] while a file of one of them was written by
  /// someone else (an agent's reply, a pull) and before the watch said so.
  /// Nothing is written over it blind: the folder is read again, and the
  /// tab's change to each note is applied to the version now on disk
  /// ([mergeReviewNote]: its replies are kept, the members the tab changed
  /// take the tab's value).
  void _applyOverOutsideChange(String folder, List<Annotation> changed) {
    final bases = <String, Annotation?>{
      for (final n in changed) n.id: _base[n.id],
    };
    reload();
    if (!state.active) return;
    final readOnly = state.readOnlyIds;
    final notes = List<Annotation>.of(_notes);
    for (final ours in changed) {
      // A file that no longer reads keeps the tab's version on screen and is
      // not written over (reload).
      if (readOnly.contains(ours.id)) continue;
      final theirs = _base[ours.id];
      final merged = theirs == null
          ? ours
          : mergeReviewNote(base: bases[ours.id], ours: ours, theirs: theirs);
      final i = notes.indexWhere((n) => n.id == ours.id);
      if (i < 0) {
        notes.add(merged);
      } else {
        notes[i] = merged;
      }
      _write(folder, merged);
    }
    notes.sort(compareReviewNotes);
    _setNotes(notes);
  }

  /// The user deleted note [id] (the panel's Delete, a layer's delete): its
  /// file goes too. A note whose file does not read is left alone.
  void noteDeleted(String id) {
    if (!state.active || state.readOnlyIds.contains(id)) return;
    try {
      deleteReviewNote(state.folder!, id);
      _read.remove(id);
      _base.remove(id);
      _baseText.remove(id);
    } on Object catch (e) {
      debugPrint('netcrux: could not delete note $id: $e');
    }
    _failed.remove(id);
    _publishFailures();
  }

  /// Replaces the tab's notes with a session's [notes]. In folder mode the
  /// folder's notes win and the session's other notes are written into it,
  /// once; nothing in the folder is deleted. In session mode the session's
  /// notes are the tab's, as before the folder existed.
  void loadSessionNotes(List<Annotation> notes) {
    _retarget(ref.read(reviewNotesAnchorProvider));
    final folder = state.folder;
    if (state.active && folder != null) {
      _stopWatching();
      _activate(folder, merge: notes);
      return;
    }
    _setNotes(List<Annotation>.of(notes));
  }

  /// Keep Notes in a Folder: writes every note of the tab into the folder
  /// its design names and keeps them there from now on. Returns false when
  /// the tab has no design or already keeps its notes in a folder.
  bool moveToFolder() {
    final folder = state.folder;
    if (folder == null || state.active || kIsWeb) return false;
    try {
      Directory(folder).createSync(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('netcrux: could not create $folder: $e');
      return false;
    }
    _activate(folder, merge: _notes);
    return true;
  }

  /// Keep Notes in the Session: the tab keeps its notes, and the note files
  /// it read are deleted, then the folder when it is empty. Returns false,
  /// changing nothing, while any file does not read: deleting the folder
  /// would lose the note in it.
  bool moveToSession() {
    final folder = state.folder;
    if (!state.active || folder == null || state.problems.isNotEmpty) {
      return false;
    }
    _stopWatching();
    for (final id in _read.keys.toList()) {
      try {
        deleteReviewNote(folder, id);
      } on FileSystemException catch (e) {
        debugPrint('netcrux: could not delete note $id: $e');
      }
    }
    _forgetDisk();
    final dir = Directory(folder);
    try {
      if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
    } on FileSystemException catch (e) {
      debugPrint('netcrux: could not remove $folder: $e');
    }
    state = ReviewNotesSyncState(folder: folder);
    return true;
  }

  /// Re-reads the folder after a change on disk.
  @visibleForTesting
  void reload() {
    final folder = state.folder;
    if (!state.active || folder == null) return;
    if (!Directory(folder).existsSync()) {
      _stopWatching();
      _forgetDisk();
      state = ReviewNotesSyncState(folder: folder, folderRemoved: true);
      return;
    }
    final reading = readReviewNotesFolder(folder);
    final current = <String, Annotation>{for (final n in _notes) n.id: n};
    final next = <String, Annotation>{for (final n in reading.notes) n.id: n};
    // A note whose file no longer reads keeps its last good version.
    for (final problem in reading.problems) {
      final kept = current[problem.noteId];
      if (kept != null) next[kept.id] = kept;
    }
    // A note whose write failed is the tab's until a write succeeds; what
    // the disk holds for it is older.
    _failed.removeWhere((id, _) => !current.containsKey(id));
    for (final id in _failed.keys) {
      next[id] = current[id]!;
    }
    _remember(reading);
    final notes = next.values.toList()..sort(compareReviewNotes);
    _setNotes(notes);
    state = ReviewNotesSyncState(
      folder: folder,
      active: true,
      problems: reading.problems,
      writeFailures: _failures,
      copiedFrom: state.copiedFrom,
    );
  }

  void _startWatching(String folder) {
    if (kIsWeb) return;
    final watcher = FileWatcherService(
      watchFactory: ref.read(reviewNotesWatchFactoryProvider) ?? _watchFolder,
      statReader: reviewNotesFolderState,
      pollInterval: ref.read(reviewNotesPollIntervalProvider),
    );
    _events = watcher.events.listen((_) => reload());
    _stops = watcher.stopped.listen((_) => reload());
    watcher.startWatching(folder);
    _watcher = watcher;
  }

  void _stopWatching() {
    unawaited(_events?.cancel());
    unawaited(_stops?.cancel());
    _events = null;
    _stops = null;
    _watcher?.dispose();
    _watcher = null;
  }
}

/// Adds a reply signed [author] (null for unsigned) to note [id] of the tab,
/// unless the note is read-only (its file does not read). Returns whether it
/// was added.
bool addReviewNoteReply(
  ProviderContainer tab,
  String id,
  String text, {
  required String? author,
  DateTime Function() clock = DateTime.now,
}) {
  if (text.trim().isEmpty) return false;
  if (tab.read(reviewNotesSyncProvider).readOnlyIds.contains(id)) return false;
  final state = tab.read(annotationStateProvider.notifier);
  final notes = tab.read(annotationStateProvider).annotations;
  final i = notes.indexWhere((n) => n.id == id);
  if (i < 0) return false;
  final note = notes[i];
  final next = List<Annotation>.of(notes)
    ..[i] = note.copyWith(
      replies: <AnnotationReply>[
        ...note.replies,
        AnnotationReply(
          createdAtMillis: clock().millisecondsSinceEpoch,
          text: text.trim(),
          author: author == null || author.trim().isEmpty
              ? null
              : author.trim(),
        ),
      ],
    );
  state.setAnnotations(next);
  return true;
}

/// Resolves or reopens note [id]'s thread, unless it is read-only. Returns
/// whether it changed.
bool setReviewNoteResolved(
  ProviderContainer tab,
  String id, {
  required bool resolved,
}) {
  if (tab.read(reviewNotesSyncProvider).readOnlyIds.contains(id)) return false;
  final state = tab.read(annotationStateProvider.notifier);
  final notes = tab.read(annotationStateProvider).annotations;
  final i = notes.indexWhere((n) => n.id == id);
  if (i < 0 || notes[i].threadResolved == resolved) return false;
  state.setAnnotations(
    List<Annotation>.of(notes)
      ..[i] = notes[i].copyWith(threadResolved: resolved),
  );
  return true;
}

/// The note whose reply field the Annotations panel should open and focus:
/// a callout's Reply asks, the panel's thread answers and acknowledges.
///
/// Per tab: re-bound in `netcruxTabOverridesFactory`.
final reviewReplyFocusRequestProvider =
    NotifierProvider<ReviewReplyFocusRequest, String?>(
      ReviewReplyFocusRequest.new,
      name: 'reviewReplyFocusRequestProvider',
    );

/// Notifier behind [reviewReplyFocusRequestProvider].
class ReviewReplyFocusRequest extends Notifier<String?> {
  @override
  String? build() => null;

  /// Asks for note [id]'s reply field.
  // ignore: use_setters_to_change_properties
  void request(String id) => state = id;

  /// The request for [id] was answered.
  void acknowledge(String id) {
    if (state == id) state = null;
  }
}

/// The display path of [folder]: its name, for a short message.
String reviewNotesFolderName(String folder) => p.basename(folder);
