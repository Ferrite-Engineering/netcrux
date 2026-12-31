// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Resolution of the native layout engine library, `elk_ffi`, the C ABI over
// the vendored elkrs port of the Eclipse Layout Kernel (`native/elk_ffi`).
// Every desktop build compiles, bundles and signs it; the layout worker opens
// it through [openElkFfiLibrary] rather than guessing at a file name.

import 'dart:ffi' as ffi;
import 'dart:io';

/// Opens a library by name or path. Injectable so tests can observe or stub
/// the `dlopen` without touching the filesystem probe.
typedef ElkFfiLibraryOpener = ffi.DynamicLibrary Function(String path);

ffi.DynamicLibrary _dlopen(String path) => ffi.DynamicLibrary.open(path);

/// The platform file name of the layout engine library, e.g.
/// `libelk_ffi.dylib`. Throws [UnsupportedError] where no native build
/// exists (the web edition runs the same port as WebAssembly instead).
String elkFfiLibraryFileName() {
  if (Platform.isLinux || Platform.isAndroid) return 'libelk_ffi.so';
  if (Platform.isMacOS) return 'libelk_ffi.dylib';
  if (Platform.isWindows) return 'elk_ffi.dll';
  throw UnsupportedError(
    'elk_ffi: no native layout library for ${Platform.operatingSystem}',
  );
}

/// Resolves and opens the layout engine library, for the desktop app and
/// the tests.
///
/// The lookup order is:
///
/// 1. **`../lib/` beside the running executable** as an absolute path
///    ([elkFfiBundlePath]), when that file exists: the headless `netcrux`
///    binary's bundle (`bin/netcrux`, `lib/`). Tried first, so a bundled
///    library is never shadowed by one of the same name that the loader
///    finds elsewhere. The desktop app has no `lib/` there.
/// 2. **Bare name**, the desktop app's path. In a packaged desktop build
///    the library lives in the `.app`'s Frameworks/ directory (macOS), next
///    to the executable (Windows), or in the bundle's `lib/` subtree
///    (Linux); the dynamic loader finds it without an explicit path. In a
///    compiled program this is the last step: nothing below runs.
/// 3. **`native/elk_ffi/target/{release,debug}/...`** under a probed root,
///    or `target/<triple>/{release,debug}/...` for a build with an explicit
///    `--target`, only on a development runtime ([isElkFfiDevRuntime]: the
///    Dart VM or `flutter_tester`), the `flutter test` path. The test
///    process has no bundle, so the bare name throws; falling back to the
///    path `cargo build` produces lets the tests find the library on a
///    developer machine or CI runner without any extra setup. Probed roots
///    are [Directory.current] (the open-core checkout) and
///    `{Directory.current}/netcrux` (the Pro overlay, which consumes this
///    repo as a `./netcrux` submodule and runs `flutter test` one level up).
///    A compiled program never probes the working directory: it may be an
///    untrusted checkout.
///
/// If every development candidate misses, the bare name is retried so the
/// caller sees the platform's own error message rather than a generic "not
/// found". [executable] stands in for [Platform.resolvedExecutable] in
/// tests.
ffi.DynamicLibrary openElkFfiLibrary({
  ElkFfiLibraryOpener opener = _dlopen,
  String? executable,
}) {
  final fileName = elkFfiLibraryFileName();
  final bundled = elkFfiBundlePath(executable: executable);
  if (bundled != null) return opener(bundled);
  if (!isElkFfiDevRuntime(executable: executable)) return opener(fileName);
  try {
    return opener(fileName);
  } on Object {
    // Fall through to the development-build probes below.
  }
  final path = elkFfiDevBuildPath();
  if (path != null) return opener(path);
  return opener(fileName);
}

/// Resolves and opens the layout engine library for the headless command
/// line (`netcrux render` and the `render` MCP tool).
///
/// A compiled binary opens only the absolute bundle path
/// ([elkFfiBundleCandidate]): never a bare name, which the loader may look
/// up in the working directory (Windows' `LoadLibrary`, macOS `dlopen`),
/// and never a development build under the working directory. Both would
/// let a command started in an untrusted checkout run a library planted
/// there. When the bundled file is missing it throws an [ArgumentError]
/// naming the path it expected. On a development runtime
/// ([isElkFfiDevRuntime]) it resolves as [openElkFfiLibrary] does, so the
/// tests and `dart run` find a `cargo build`.
ffi.DynamicLibrary openElkFfiCommandLineLibrary({
  ElkFfiLibraryOpener opener = _dlopen,
  String? executable,
}) {
  final bundled = elkFfiBundlePath(executable: executable);
  if (bundled != null) return opener(bundled);
  if (isElkFfiDevRuntime(executable: executable)) {
    return openElkFfiLibrary(opener: opener, executable: executable);
  }
  throw ArgumentError(
    'not found at ${elkFfiBundleCandidate(executable: executable)}',
  );
}

/// Whether [executable] (the running program by default) is a development
/// runtime, the Dart VM (`dart`) or Flutter's test host (`flutter_tester`),
/// rather than a compiled program. Only a development runtime probes the
/// working directory for a `cargo build` of the library.
bool isElkFfiDevRuntime({String? executable}) {
  final exe = executable ?? Platform.resolvedExecutable;
  var base = exe.split(RegExp(r'[/\\]')).last.toLowerCase();
  if (base.endsWith('.exe')) base = base.substring(0, base.length - 4);
  return base == 'dart' || base == 'flutter_tester';
}

/// The absolute path where a `dart build cli` bundle keeps the layout
/// engine library: `lib/` beside the directory of [executable] (the running
/// program by default), e.g. `<bundle>/lib/libelk_ffi.dylib` for
/// `<bundle>/bin/netcrux`, whether or not the file exists.
String elkFfiBundleCandidate({String? executable}) {
  final exe = File(executable ?? Platform.resolvedExecutable).absolute;
  final bin = exe.parent;
  return '${bin.parent.path}${Platform.pathSeparator}lib'
      '${Platform.pathSeparator}${elkFfiLibraryFileName()}';
}

/// [elkFfiBundleCandidate] when that file exists, else `null`.
String? elkFfiBundlePath({String? executable}) {
  final candidate = elkFfiBundleCandidate(executable: executable);
  return File(candidate).existsSync() ? candidate : null;
}

/// The first existing `cargo build` output of the layout engine library under
/// the probed checkout roots (see [openElkFfiLibrary]), or `null` when none
/// has been built. Release is preferred over debug.
String? elkFfiDevBuildPath() {
  final fileName = elkFfiLibraryFileName();
  final cwd = Directory.current.path;
  const profiles = <String>['release', 'debug'];
  for (final root in <String>[cwd, '$cwd/netcrux']) {
    for (final profile in profiles) {
      final target = '$root/native/elk_ffi/target';
      final candidate = '$target/$profile/$fileName';
      if (File(candidate).existsSync()) return candidate;
      // A build for an explicit `--target <triple>` lands one level deeper,
      // in `target/<triple>/<profile>/`.
      final targetDir = Directory(target);
      if (!targetDir.existsSync()) continue;
      final triples =
          targetDir
              .listSync()
              .whereType<Directory>()
              .map((d) => d.path)
              .toList()
            ..sort();
      for (final triple in triples) {
        final crossBuild = '$triple/$profile/$fileName';
        if (File(crossBuild).existsSync()) return crossBuild;
      }
    }
  }
  return null;
}
