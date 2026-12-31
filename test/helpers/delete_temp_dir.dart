// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

/// Deletes [dir] and what is in it for a test's teardown.
///
/// This is the backstop for a handle that is not closed yet: on Windows a
/// file still open (a save that is landing, a worker isolate finishing a
/// read, a scanner looking at a file just written) makes the delete fail with
/// errno 32, "being used by another process". Where a test can close the
/// handle itself it should, and then delete with this anyway.
///
/// Only that one failure is retried, and only on Windows ([isWindows]): the
/// delete is tried again every [step] for up to [budget], then the last
/// [PathAccessException] is rethrown. Every other error is rethrown at once,
/// and a POSIX platform, which deletes open files, never retries.
Future<void> deleteTempDir(
  Directory dir, {
  bool? isWindows,
  Duration budget = const Duration(seconds: 2),
  Duration step = const Duration(milliseconds: 50),
  void Function(Directory dir)? deleteWith,
}) async {
  final windows = isWindows ?? Platform.isWindows;
  final delete = deleteWith ?? (d) => d.deleteSync(recursive: true);
  final clock = Stopwatch()..start();
  while (true) {
    try {
      delete(dir);
      return;
    } on PathAccessException catch (e) {
      final inUse = e.osError?.errorCode == 32;
      if (!windows || !inUse || clock.elapsed >= budget) rethrow;
    }
    await Future<void>.delayed(step);
  }
}
