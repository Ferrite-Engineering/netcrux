// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'delete_temp_dir.dart';

PathAccessException _inUse() => const PathAccessException(
  '/x',
  OSError('The process cannot access the file', 32),
  'Deletion failed',
);

void main() {
  const fast = Duration(milliseconds: 1);

  test('a delete that works is done once', () async {
    var calls = 0;
    await deleteTempDir(
      Directory('/x'),
      isWindows: true,
      deleteWith: (_) => calls++,
    );
    expect(calls, 1);
  });

  test('on Windows a file in use is retried until it is free', () async {
    var calls = 0;
    await deleteTempDir(
      Directory('/x'),
      isWindows: true,
      step: fast,
      deleteWith: (_) {
        if (++calls < 4) throw _inUse();
      },
    );
    expect(calls, 4);
  });

  test('on Windows a file that stays in use is rethrown after the budget', () {
    var calls = 0;
    expect(
      deleteTempDir(
        Directory('/x'),
        isWindows: true,
        budget: const Duration(milliseconds: 20),
        step: fast,
        deleteWith: (_) {
          calls++;
          throw _inUse();
        },
      ),
      throwsA(isA<PathAccessException>()),
    );
    expect(calls, greaterThanOrEqualTo(1));
  });

  test('on POSIX it is never retried', () async {
    var calls = 0;
    await expectLater(
      deleteTempDir(
        Directory('/x'),
        isWindows: false,
        step: fast,
        deleteWith: (_) {
          calls++;
          throw _inUse();
        },
      ),
      throwsA(isA<PathAccessException>()),
    );
    expect(calls, 1);
  });

  test('another error, or another errno, is rethrown at once', () async {
    var calls = 0;
    await expectLater(
      deleteTempDir(
        Directory('/x'),
        isWindows: true,
        step: fast,
        deleteWith: (_) {
          calls++;
          throw const PathAccessException('/x', OSError('denied', 5));
        },
      ),
      throwsA(isA<PathAccessException>()),
    );
    expect(calls, 1);
    await expectLater(
      deleteTempDir(
        Directory('/x'),
        step: fast,
        deleteWith: (_) => throw const FileSystemException('other'),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a real directory is removed', () async {
    final dir = Directory.systemTemp.createTempSync('delete_temp_dir_');
    File('${dir.path}/a').writeAsStringSync('a');
    await deleteTempDir(dir);
    expect(dir.existsSync(), isFalse);
  });
}
