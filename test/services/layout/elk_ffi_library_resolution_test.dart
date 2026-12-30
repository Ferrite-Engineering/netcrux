// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Which files the layout engine library resolution tries, and in what order:
// a compiled binary opens its bundle's library by absolute path first and
// never one in the working directory, which may be an untrusted checkout.

import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/services/layout/elk_ffi_library_io.dart';
import 'package:netcrux/services/layout/elk_layout_core.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late Directory previous;
  late String lib;

  setUp(() {
    previous = Directory.current;
    root = Directory.systemTemp.createTempSync('elk_ffi_resolve_');
    // The working directory holds a planted library under every name a
    // probe could reach: the bare name and a development build.
    Directory.current = root;
    lib = elkFfiLibraryFileName();
    File(p.join(root.path, lib)).createSync();
    File(
      p.join(root.path, 'native', 'elk_ffi', 'target', 'release', lib),
    ).createSync(recursive: true);
  });

  tearDown(() {
    Directory.current = previous;
    root.deleteSync(recursive: true);
  });

  /// A `dart build cli` bundle under the temp root: `bin/netcrux` and, when
  /// [withLibrary], `lib/<library>`. Returns the executable's path.
  String bundle({required bool withLibrary}) {
    final bin = File(p.join(root.path, 'install', 'bin', 'netcrux'))
      ..createSync(recursive: true);
    if (withLibrary) {
      File(
        p.join(root.path, 'install', 'lib', lib),
      ).createSync(recursive: true);
    }
    return bin.path;
  }

  /// An opener that records each path and fails every one of them.
  ElkFfiLibraryOpener recording(List<String> tried) => (path) {
    tried.add(path);
    throw ArgumentError('refused by the test: $path');
  };

  group('elkFfiBundlePath', () {
    test('is lib/<library> beside the bin/ of the executable', () {
      final exe = bundle(withLibrary: true);
      expect(
        elkFfiBundlePath(executable: exe),
        p.join(root.path, 'install', 'lib', lib),
      );
      expect(
        elkFfiBundleCandidate(executable: exe),
        p.join(root.path, 'install', 'lib', lib),
      );
    });

    test('is null when the bundle has no library', () {
      final exe = bundle(withLibrary: false);
      expect(elkFfiBundlePath(executable: exe), isNull);
      expect(
        elkFfiBundleCandidate(executable: exe),
        p.join(root.path, 'install', 'lib', lib),
      );
    });

    test('is absolute for a relative executable path', () {
      bundle(withLibrary: true);
      final found = elkFfiBundlePath(
        executable: p.join('install', 'bin', 'netcrux'),
      );
      expect(found, isNotNull);
      expect(p.isAbsolute(found!), isTrue);
    });
  });

  group('isElkFfiDevRuntime', () {
    test('the Dart VM and flutter_tester are development runtimes', () {
      for (final exe in <String>[
        '/sdk/bin/dart',
        r'C:\sdk\bin\dart.exe',
        '/sdk/bin/cache/artifacts/engine/darwin-x64/flutter_tester',
        r'C:\sdk\flutter_tester.exe',
      ]) {
        expect(isElkFfiDevRuntime(executable: exe), isTrue, reason: exe);
      }
    });

    test('a compiled netcrux binary or the app is not', () {
      for (final exe in <String>[
        '/opt/netcrux/bin/netcrux',
        r'C:\netcrux\bin\netcrux.exe',
        '/Applications/NetCrux.app/Contents/MacOS/NetCrux',
        '/opt/netcrux/bin/darter',
      ]) {
        expect(isElkFfiDevRuntime(executable: exe), isFalse, reason: exe);
      }
    });
  });

  group('the command line', () {
    test('opens the bundle path first and tries nothing in the working '
        'directory', () {
      final exe = bundle(withLibrary: true);
      final tried = <String>[];
      expect(
        () => openElkFfiCommandLineLibrary(
          opener: recording(tried),
          executable: exe,
        ),
        throwsArgumentError,
      );
      expect(tried, <String>[p.join(root.path, 'install', 'lib', lib)]);
    });

    test('refuses, naming the expected file, when the bundle has no '
        'library; nothing else is tried', () {
      final exe = bundle(withLibrary: false);
      final tried = <String>[];
      expect(
        () => openElkFfiCommandLineLibrary(
          opener: recording(tried),
          executable: exe,
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '${e.message}',
            'message',
            contains(p.join(root.path, 'install', 'lib', lib)),
          ),
        ),
      );
      expect(tried, isEmpty);
    });

    test('the solver turns that refusal into engineUnavailable naming the '
        'library', () {
      final exe = bundle(withLibrary: false);
      final tried = <String>[];
      expect(
        () => NativeElkSolver.open(
          opener: recording(tried),
          commandLine: true,
          executable: exe,
        ),
        throwsA(
          isA<LayoutException>()
              .having(
                (e) => e.kind,
                'kind',
                LayoutFailureKind.engineUnavailable,
              )
              .having((e) => e.engineFile, 'engineFile', lib)
              .having(
                (e) => e.message,
                'message',
                contains(p.join('install', 'lib', lib)),
              ),
        ),
      );
      expect(tried, isEmpty);
    });

    test('on a development runtime it falls back to the cargo build', () {
      final tried = <String>[];
      expect(
        () => openElkFfiCommandLineLibrary(
          opener: recording(tried),
          executable: '/sdk/bin/dart',
        ),
        throwsArgumentError,
      );
      expect(tried, contains(lib));
      expect(
        tried.map((t) => t.endsWith(p.join('target', 'release', lib))),
        contains(isTrue),
      );
    });
  });

  group('the desktop app', () {
    test('a compiled program tries the bare name alone, never a '
        'development build in the working directory', () {
      final tried = <String>[];
      expect(
        () => openElkFfiLibrary(
          opener: recording(tried),
          executable: '/Applications/NetCrux.app/Contents/MacOS/NetCrux',
        ),
        throwsArgumentError,
      );
      expect(tried, <String>[lib]);
    });

    test('a bundle library, when there is one, comes before the bare name', () {
      final exe = bundle(withLibrary: true);
      final tried = <String>[];
      final opened = <String>[];
      ffi.DynamicLibrary first(String path) {
        tried.add(path);
        if (tried.length == 1) {
          opened.add(path);
          return ffi.DynamicLibrary.executable();
        }
        throw ArgumentError('not reached');
      }

      openElkFfiLibrary(opener: first, executable: exe);
      expect(opened, <String>[p.join(root.path, 'install', 'lib', lib)]);
    });
  });
}
