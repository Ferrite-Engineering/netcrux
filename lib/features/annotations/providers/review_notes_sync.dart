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

/// The `design.fingerprint` value of the design this tab shows, computed as
/// the `netcrux` command line computes it ([netDesignFingerprintOf]), so a
/// note written here and one written by `add-note` compare. Null while it is
/// computed, for an empty tab, and when a file cannot be read.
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
  final files = <String>[
    for (final f in project.sourceFiles)
      if (!NetcruxProject.isLibertyPath(f)) f,
  ];
  if (files.isEmpty || kIsWeb) return Future<String?>.value();
  final top = project.topModule.isEmpty ? null : project.topModule;
  final defines = Map<String, String>.of(project.defines);
  return Isolate.run(
    () =>
        netDesignFingerprintOf(files: files, top: top, defines: defines)?.value,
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

  /// The ids of notes whose file does not read: read-only until fixed.
  Set<String> get readOnlyIds => <String>{for (final p in problems) p.noteId};

  @override
  bool operator ==(Object other) =>
      other is ReviewNotesSyncState &&
      other.folder == folder &&
      other.active == active &&
      other.folderRemoved == folderRemoved &&
      listEquals(other.problems, problems);

  @override
  int get hashCode =>
      Object.hash(folder, active, folderRemoved, Object.hashAll(problems));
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

  /// Each note's file text as last read or written, by id.
  final Map<String, String> _onDisk = <String, String>{};

  /// True while this notifier itself replaces the tab's notes, so the store
  /// listener does not write them straight back.
  bool _applying = false;

  @override
  ReviewNotesSyncState build() {
    ref
      ..listen<String?>(reviewNotesAnchorProvider, (_, next) => _retarget(next))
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
    final folder = anchor == null ? null : reviewNotesFolderFor(anchor);
    if (folder == state.folder && (state.active || folder == null)) return;
    final wasActive = state.active;
    _stopWatching();
    _onDisk.clear();
    if (folder != null && !kIsWeb && Directory(folder).existsSync()) {
      _activate(folder, merge: _notes);
      return;
    }
    if (wasActive) {
      // The tab moved off a design whose notes live in its folder; they are
      // still there on disk.
      _setNotes(const <Annotation>[]);
    }
    state = ReviewNotesSyncState(folder: folder);
  }

  /// Reads [folder], takes its notes, and writes in each note of [merge]
  /// whose id the folder does not have: the folder's version wins.
  void _activate(String folder, {required List<Annotation> merge}) {
    final reading = readReviewNotesFolder(folder);
    _onDisk
      ..clear()
      ..addAll(reading.texts);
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
    );
    _startWatching(folder);
  }

  void _write(String folder, Annotation note) {
    try {
      writeReviewNote(folder, note);
      _onDisk[note.id] = encodeReviewNote(note);
    } on Object catch (e) {
      debugPrint('netcrux: could not write note ${note.id}: $e');
    }
  }

  void _onNotesChanged(List<Annotation> notes) {
    if (_applying || !state.active) return;
    final folder = state.folder!;
    final readOnly = state.readOnlyIds;
    final renamed = <Annotation>[];
    for (final note in notes) {
      if (readOnly.contains(note.id)) continue;
      if (!isReviewNoteFileId(note.id)) {
        renamed.add(note);
        continue;
      }
      final text = encodeReviewNote(note);
      if (_onDisk[note.id] == text) continue;
      _write(folder, note);
    }
    if (renamed.isNotEmpty) {
      // A note whose id cannot name a file (one a session brought) takes a
      // stable safe id, then is written like any other.
      final next = <Annotation>[
        for (final n in notes)
          if (renamed.contains(n))
            n.copyWith(id: fileSafeReviewNoteId(n.id))
          else
            n,
      ];
      ref.read(annotationStateProvider.notifier).setAnnotations(next);
    }
  }

  /// The user deleted note [id] (the panel's Delete, a layer's delete): its
  /// file goes too. A note whose file does not read is left alone.
  void noteDeleted(String id) {
    if (!state.active || state.readOnlyIds.contains(id)) return;
    try {
      deleteReviewNote(state.folder!, id);
      _onDisk.remove(id);
    } on Object catch (e) {
      debugPrint('netcrux: could not delete note $id: $e');
    }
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
    for (final id in _onDisk.keys.toList()) {
      try {
        deleteReviewNote(folder, id);
      } on FileSystemException catch (e) {
        debugPrint('netcrux: could not delete note $id: $e');
      }
    }
    _onDisk.clear();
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
      _onDisk.clear();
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
    _onDisk
      ..clear()
      ..addAll(reading.texts);
    final notes = next.values.toList()..sort(compareReviewNotes);
    _setNotes(notes);
    state = ReviewNotesSyncState(
      folder: folder,
      active: true,
      problems: reading.problems,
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
