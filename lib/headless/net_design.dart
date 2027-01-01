// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The design every headless `netcrux` command reads: what its `design`
/// arguments name, the files those name in turn, and the elaborated model.
///
/// A design is Verilog, SystemVerilog or VHDL sources (and `-f` filelists of
/// them), elaborated by Yosys with the request the app sends; one Yosys JSON
/// netlist, read by the app's own netlist reader; or one `.crux-project`
/// manifest, which names either. Every reader here is the app's.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crux_mcp/crux_mcp.dart';
import 'package:crux_project/crux_project.dart';
import 'package:crux_yosys/crux_yosys.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/project/netcrux_project.dart';
import 'package:netcrux/services/file_open/crux_project_resolution.dart';
import 'package:netcrux/services/filelist/filelist_reader.dart';
import 'package:netcrux/services/host_bridge/element_source_location.dart';
import 'package:netcrux/services/links/netcrux_link_target.dart';
import 'package:netcrux/services/yosys/elaboration_request.dart';
import 'package:netcrux/services/yosys/elaboration_timeout_provider.dart';
import 'package:netcrux/services/yosys/isolate_netlist_parser.dart';
import 'package:netcrux/services/yosys/path_augmenting_process_runner.dart';
import 'package:netcrux/services/yosys/sv_frontend_gap.dart';
import 'package:path/path.dart' as p;

/// The `design.fingerprint.scheme` of every NetCrux document: SHA-256 over
/// one line per design file, in the order read (the netlist, or the sources
/// after every filelist is expanded, then each cell library a command was
/// given with `--liberty`): the SHA-256 of its bytes in hex, two
/// spaces, its base name and a newline (`sha256sum`'s format, without the
/// directory, so a design keeps its fingerprint when it moves); then
/// `top=<module>` and a newline, `<module>` empty when none was asked for;
/// then `define <NAME>=<value>` and a newline for each define, sorted by
/// name. Files a source pulls in with `include` are not covered, so a
/// header edit leaves the fingerprint as it was; the design is still
/// elaborated again ([NetDesignReader.read]).
const String kNetDesignFingerprintScheme = 'netcrux-design-sha256/1';

/// The engine a document names when Yosys elaborated the design.
const String kYosysEngineName = 'yosys';

/// What an engine's `path` member holds for a probe that reported
/// [executablePath]: the path when it names a directory (the binary that ran,
/// as the probe gave it), `null` when it is a bare command name such as
/// `yosys`, which the operating system resolved from `PATH` and this product
/// did not. LintCrux and WaveCrux write `null` for the same situation.
@visibleForTesting
String? engineDocumentPath(String? executablePath) {
  if (executablePath == null) return null;
  final named = executablePath.contains('/') || executablePath.contains(r'\');
  return named ? executablePath : null;
}

/// A design argument refused before anything was elaborated: the command
/// writes a document with [outcome] and [diagnostic], and runs nothing more.
class NetDesignException implements Exception {
  /// A refusal ending in [outcome], said by [diagnostic], after [engines]
  /// ran.
  const NetDesignException(
    this.outcome,
    this.diagnostic, {
    this.engines = const <McpEngine>[],
  });

  /// How the command ends.
  final McpOutcome outcome;

  /// Why.
  final McpDiagnostic diagnostic;

  /// The engines that ran before the refusal.
  final List<McpEngine> engines;

  @override
  String toString() => diagnostic.message;
}

NetDesignException _usage(String code, String message, {String? fix}) =>
    NetDesignException(
      McpOutcome.usageError,
      McpDiagnostic.error(code, message, fix: fix),
    );

NetDesignException _input(String code, String message, {String? fix}) =>
    NetDesignException(
      McpOutcome.inputError,
      McpDiagnostic.error(code, message, fix: fix),
    );

/// What a `design` argument is, by its name.
enum NetDesignFileKind {
  /// A Yosys JSON netlist (`.json`).
  netlist,

  /// A `<design>.crux-project` manifest.
  manifest,

  /// A Vivado-style `.f` filelist.
  filelist,

  /// A Liberty cell library (`.lib`, `.liberty`).
  liberty,

  /// A NetCrux project, session or workspace file, which the command line
  /// does not read.
  netcruxFile,

  /// An HDL source: anything else.
  source,
}

/// The kind of [path], by its name alone.
NetDesignFileKind netDesignFileKind(String path) {
  final lower = path.toLowerCase();
  final base = p.basename(lower);
  if (lower.endsWith('.netcrux-project') ||
      lower.endsWith('.netcrux') ||
      lower.endsWith('.netcrux-workspace')) {
    return NetDesignFileKind.netcruxFile;
  }
  if (lower.endsWith('.$kCruxProjectExtension') || base == '.crux-project') {
    return NetDesignFileKind.manifest;
  }
  if (lower.endsWith('.$kFilelistExtension')) return NetDesignFileKind.filelist;
  if (NetcruxProject.isLibertyPath(path)) return NetDesignFileKind.liberty;
  if (NetcruxProject.isNetlistJsonPath(path)) return NetDesignFileKind.netlist;
  return NetDesignFileKind.source;
}

/// Why a design's locations carry no link, when the cause is a design the
/// caller can change. Each has one fix: give a Yosys JSON netlist, or one
/// source file and no `--top`.
enum NetNoLinkReason {
  /// Two or more source files: a link opens one file alone.
  severalSources,

  /// A `.f` filelist.
  filelist,

  /// A `.crux-project` manifest of sources.
  manifest,

  /// One source file given a top other than the one Yosys picks for it.
  otherTop,
}

/// The one `link.unavailable` warning that says why a design has no links.
McpDiagnostic netNoLinkWarning(NetNoLinkReason reason) {
  const fix =
      'synthesize to a Yosys JSON netlist and give that file '
      "(`yosys -p 'read_verilog -sv a.sv b.sv; prep -top <top>; write_json "
      "design.json'`), or give one source file and leave out --top";
  return McpDiagnostic.warning(
    'link.unavailable',
    switch (reason) {
      NetNoLinkReason.severalSources =>
        'the design is several source files, and a NetCrux link opens one '
            'file alone; locations carry no link',
      NetNoLinkReason.filelist =>
        'the design is a filelist of sources, and a NetCrux link opens one '
            'file alone; locations carry no link',
      NetNoLinkReason.manifest =>
        'the design is the sources of a .crux-project manifest, and a '
            'NetCrux link opens one file alone; locations carry no link',
      NetNoLinkReason.otherTop =>
        'a NetCrux link opens its file with the top Yosys picks, and --top '
            'names another; locations carry no link',
    },
    fix: fix,
  );
}

/// The design a command's arguments name, every file resolved, before
/// anything is elaborated.
@immutable
class NetDesignInput {
  const NetDesignInput._({
    required this.files,
    required this.citation,
    required this.linked,
    this.top,
    this.declaredTop,
    this.netlist,
    this.project,
    this.citesDeclaringFile = false,
    this.linkedAtItsOwnTop = false,
    this.noLinkReason,
    this.libertyStubPath,
  });

  /// The generated black-box stub file of the cell libraries given with the
  /// design ([withCellLibraries]), read by Yosys before the sources, as the
  /// app reads it; null when none were given or the design is a netlist.
  final String? libertyStubPath;

  /// This design with the cell libraries [libraries] (Liberty files, made
  /// absolute) and, for sources, their stub file [stubPath]: the libraries
  /// join [files] after the design's own, so the fingerprint and the held
  /// design cover them, and Yosys reads the stubs. A netlist takes no stub;
  /// its libraries only draw its cells.
  NetDesignInput withCellLibraries(
    List<String> libraries, {
    String? stubPath,
  }) => NetDesignInput._(
    files: List<String>.unmodifiable(<String>[...files, ...libraries]),
    citation: citation,
    linked: linked,
    top: top,
    declaredTop: declaredTop,
    netlist: netlist,
    project: project,
    citesDeclaringFile: citesDeclaringFile,
    linkedAtItsOwnTop: linkedAtItsOwnTop,
    noLinkReason: noLinkReason,
    libertyStubPath: project == null ? null : stubPath,
  );

  /// Why [linked] is false, when a design the caller can change is the cause;
  /// null for a netlist and for a file no link opens.
  final NetNoLinkReason? noLinkReason;

  /// The top module asked for: `--top`, or the one a manifest declares;
  /// null to take the one Yosys or the netlist marks.
  final String? top;

  /// The top module the design declares itself, whatever [top] was asked
  /// for: a `.crux-project` manifest's own top; null for sources, filelists
  /// and netlists. A review note's fingerprint covers this top, never `--top`
  /// ([netDesignNoteFingerprint]).
  final String? declaredTop;

  /// The design's own files, in the order read: the netlist, or the
  /// sources once every filelist and manifest is expanded. The fingerprint
  /// covers these.
  final List<String> files;

  /// The file every location in the answer names, unless
  /// [citesDeclaringFile] names another for a location without a link.
  final String citation;

  /// Whether a location without a link names the source file that declares
  /// its element ([declaringFile]) rather than [citation]: true for a design
  /// given as source files on the command line, where the first of them says
  /// nothing about the element. A netlist, a filelist or a manifest is
  /// cited by that file.
  final bool citesDeclaringFile;

  /// The file a location names for an element whose Yosys `src` attribute
  /// names [srcFile]: the design file it is, matched as a path or, for a
  /// relative `src`, by its trailing path segments when exactly one design
  /// file ends with them; else [srcFile] itself when it is absolute (a header
  /// a source includes); else null, and the location names [citation].
  String? declaringFile(String srcFile) {
    for (final file in files) {
      if (p.equals(file, srcFile)) return file;
    }
    if (p.isAbsolute(srcFile)) return srcFile;
    final tail = p.split(p.normalize(srcFile));
    if (tail.contains('..')) return null;
    final ending = files.where((file) {
      final parts = p.split(p.normalize(file));
      if (parts.length < tail.length) return false;
      for (var i = 1; i <= tail.length; i++) {
        if (!p.equals(parts[parts.length - i], tail[tail.length - i])) {
          return false;
        }
      }
      return true;
    }).toList();
    return ending.length == 1 ? ending.single : null;
  }

  /// Whether a NetCrux link can open [citation]: a design file a link may
  /// name. A manifest or a filelist names further files a link's
  /// confirmation never shows, so a location on one carries no link.
  final bool linked;

  /// Whether [citation], one source file given a [top], carries a link once
  /// [top] is shown to be the top that file elaborates to with no top given:
  /// what a link opens, since a link names no top. Then the link reproduces
  /// the elaboration the answer came from; with any other top it would not.
  final bool linkedAtItsOwnTop;

  /// The Yosys JSON netlist to read, when the design is one.
  final String? netlist;

  /// The sources to elaborate, when the design is HDL.
  final NetcruxProject? project;
}

/// The files the `design` arguments [design] name, after every manifest and
/// filelist is read, for the server to hold inside its root before the
/// command runs: every source, include directory, cell library and netlist,
/// and every filelist a `-f` line names (each confined before it is opened,
/// through [refuse]). A file that cannot be read is left to the command,
/// which says why.
///
/// Returns the first refusal message, or null when every file is inside.
Future<String?> checkNetDesignNamedFiles(
  List<String> design,
  String? Function(String path) refuse,
) async {
  for (final file in design) {
    final named = <String>[];
    switch (netDesignFileKind(file)) {
      case NetDesignFileKind.manifest:
        final CruxProjectManifest manifest;
        try {
          manifest = const CruxProjectParser().parseFile(file);
        } on Object {
          continue;
        }
        named.addAll(manifest.sources);
        final netlist = manifest.artifact(kNetlistArtifactKind);
        if (netlist != null) named.add(netlist);
      case NetDesignFileKind.filelist:
        final FilelistContents contents;
        try {
          contents = await FilelistReader(refuse: refuse).read(file);
        } on FilelistRefusedException catch (e) {
          return e.message;
        } on Object {
          continue;
        }
        named
          ..addAll(contents.sourceFiles)
          ..addAll(contents.includePaths)
          ..addAll(contents.libertyFiles)
          ..addAll(contents.cellModelFiles);
      case NetDesignFileKind.netlist ||
          NetDesignFileKind.liberty ||
          NetDesignFileKind.netcruxFile ||
          NetDesignFileKind.source:
        continue;
    }
    for (final path in named) {
      final refusal = refuse(path);
      if (refusal != null) return refusal;
    }
  }
  return null;
}

/// Resolves the `design` arguments [design] (absolute paths) and `--top`
/// [top] to the design to read. Throws a [NetDesignException] for an
/// argument the command cannot use; reads manifests and filelists, opens no
/// source.
Future<NetDesignInput> resolveNetDesign(
  List<String> design, {
  String? top,
}) async {
  if (design.isEmpty) {
    throw _usage('usage', 'give at least one design file');
  }
  final kinds = <String, NetDesignFileKind>{
    for (final f in design) f: netDesignFileKind(f),
  };
  for (final entry in kinds.entries) {
    if (entry.value == NetDesignFileKind.netcruxFile) {
      throw _usage(
        'design.unsupported',
        '`${entry.key}` is a NetCrux project, session or workspace file, '
            'which the command line does not read',
        fix:
            'give its sources, a Yosys JSON netlist, a .crux-project or a '
            '.f filelist',
      );
    }
  }
  for (final entry in kinds.entries) {
    if (FileSystemEntity.typeSync(entry.key) != FileSystemEntityType.file) {
      throw _input('input.not_found', '`${entry.key}` is not a file');
    }
  }
  final single = design.length == 1 ? kinds[design.single] : null;
  final alone = <NetDesignFileKind>{
    NetDesignFileKind.netlist,
    NetDesignFileKind.manifest,
  };
  if (single == null && kinds.values.any(alone.contains)) {
    throw _usage(
      'design.mixed',
      'a Yosys JSON netlist or a .crux-project is the whole design; give it '
          'alone',
    );
  }
  switch (single) {
    case NetDesignFileKind.netlist:
      return NetDesignInput._(
        files: List<String>.unmodifiable(design),
        citation: design.single,
        linked: isNetCruxLinkExtension(design.single),
        top: top,
        netlist: design.single,
      );
    case NetDesignFileKind.manifest:
      return _fromManifest(design.single, top);
    case NetDesignFileKind.filelist ||
        NetDesignFileKind.liberty ||
        NetDesignFileKind.source ||
        NetDesignFileKind.netcruxFile ||
        null:
      return await _fromSources(design, kinds, top);
  }
}

NetDesignInput _fromManifest(String manifest, String? top) {
  final resolution = const CruxProjectResolver().resolve(manifest);
  switch (resolution) {
    case ManifestNetlist(:final netlistPath):
      return NetDesignInput._(
        files: List<String>.unmodifiable(<String>[netlistPath]),
        citation: netlistPath,
        linked: isNetCruxLinkExtension(netlistPath),
        top: top,
        netlist: netlistPath,
      );
    case ManifestSources(:final sources, top: final declared):
      final liberty = sources.where(NetcruxProject.isLibertyPath).toList();
      if (liberty.isNotEmpty) throw _libertyRefusal(liberty.first);
      final chosen = top ?? declared;
      final project = NetcruxProject.create(
        sourceFiles: sources,
        topModule: chosen ?? '',
      );
      return NetDesignInput._(
        files: List<String>.unmodifiable(sources),
        citation: manifest,
        linked: false,
        noLinkReason: NetNoLinkReason.manifest,
        top: chosen,
        declaredTop: declared,
        project: project,
      );
    case ManifestUnusable(:final reason, :final detail):
      throw _input('input.manifest', switch (reason) {
        ManifestUnusableReason.invalid =>
          '`$manifest` is not a valid .crux-project manifest: $detail',
        ManifestUnusableReason.netlistMissing =>
          '`$manifest` names the netlist `$detail`, which is not on disk',
        ManifestUnusableReason.nothingToOpen =>
          '`$manifest` names neither design sources nor a netlist',
        ManifestUnusableReason.noManifestInDirectory =>
          '`$detail` holds no .crux-project manifest',
      });
    case ManifestAmbiguous(:final directory):
      throw _input(
        'input.manifest',
        '`$directory` holds more than one .crux-project manifest',
      );
    case NotAManifest():
      throw _input(
        'input.manifest',
        '`$manifest` is not a .crux-project manifest',
      );
  }
}

NetDesignException _libertyRefusal(String path) => _input(
  'design.liberty_unsupported',
  '`$path` is a Liberty cell library, which the command line does not read',
  fix:
      'give the design as a Yosys JSON netlist, or open it in the NetCrux '
      'app',
);

Future<NetDesignInput> _fromSources(
  List<String> design,
  Map<String, NetDesignFileKind> kinds,
  String? top,
) async {
  final sources = <String>[];
  final defines = <String, String>{};
  final includes = <String>[];
  String? firstFilelist;
  for (final file in design) {
    switch (kinds[file]!) {
      case NetDesignFileKind.liberty:
        throw _libertyRefusal(file);
      case NetDesignFileKind.filelist:
        firstFilelist ??= file;
        final FilelistContents contents;
        try {
          contents = await const FilelistReader().read(file);
        } on FilelistCycleException catch (e) {
          throw _input(
            'input.filelist',
            'the filelists include each other: ${e.cyclePath.join(' -> ')}',
          );
        } on FilelistNotFoundException catch (e) {
          throw _input(
            'input.filelist',
            '`${e.parentPath}` names the filelist `${e.referencedPath}`, '
                'which is not on disk',
          );
        } on FileSystemException catch (e) {
          throw _input(
            'input.unreadable',
            '`$file` could not be read: ${e.message}',
          );
        }
        if (contents.libertyFiles.isNotEmpty) {
          throw _libertyRefusal(contents.libertyFiles.first);
        }
        sources.addAll(contents.sourceFiles);
        defines.addAll(contents.defines);
        includes.addAll(contents.includePaths);
      case NetDesignFileKind.source:
        sources.add(file);
      case NetDesignFileKind.netlist ||
          NetDesignFileKind.manifest ||
          NetDesignFileKind.netcruxFile:
        // Refused above.
        throw StateError('unreachable: $file');
    }
  }
  if (sources.isEmpty) {
    throw _input('input.no_sources', 'the design names no source file');
  }
  final citation = firstFilelist ?? sources.first;
  // A link opens its file alone in a new tab, where the app picks the top
  // module itself. So only a design that one file elaborates by itself earns
  // a link: with no top, or with the top that file elaborates to without one,
  // which the reader checks once the design is read.
  final oneFile =
      firstFilelist == null &&
      sources.length == 1 &&
      isNetCruxLinkExtension(citation);
  final hasTop = top != null && top.isNotEmpty;
  return NetDesignInput._(
    files: List<String>.unmodifiable(sources),
    citation: citation,
    linked: oneFile && !hasTop,
    linkedAtItsOwnTop: oneFile && hasTop,
    noLinkReason: firstFilelist != null
        ? NetNoLinkReason.filelist
        : sources.length > 1
        ? NetNoLinkReason.severalSources
        : null,
    citesDeclaringFile: firstFilelist == null,
    top: top,
    project: NetcruxProject.create(
      sourceFiles: sources,
      topModule: top ?? '',
      defines: defines,
      includePaths: includes,
    ),
  );
}

/// [input]'s fingerprint, [kNetDesignFingerprintScheme]; null when a file
/// cannot be read.
McpDesignFingerprint? netDesignFingerprint(NetDesignInput input) =>
    netDesignFingerprintOf(
      files: input.files,
      top: input.top,
      defines: input.project?.defines ?? const <String, String>{},
    );

/// The fingerprint a review note carries for [input] (its
/// `designFingerprint`), in the [kNetDesignFingerprintScheme]
/// scheme; null when a file cannot be read.
///
/// It is the app's rule, not the document's: the files' bytes (cell
/// libraries left out, as the app leaves them out of a tab's sources), the
/// defines, and only the top a manifest declares ([NetDesignInput.declaredTop]),
/// whatever `--top` asked for. So a note `add-note --top` writes and one the
/// app writes for the same files compare as the same design, and
/// `netcrux notes --top` judges either by the same rule. The document's
/// `design.fingerprint` ([netDesignFingerprint]) still covers `--top`, as a
/// different top elaborates a different design.
McpDesignFingerprint? netDesignNoteFingerprint(NetDesignInput input) =>
    netDesignFingerprintOf(
      files: <String>[
        for (final f in input.files)
          if (!NetcruxProject.isLibertyPath(f)) f,
      ],
      top: input.declaredTop,
      defines: input.project?.defines ?? const <String, String>{},
    );

/// The [kNetDesignFingerprintScheme] fingerprint of the design read from
/// [files] (the netlist, or the sources after every filelist is expanded),
/// with [top] asked for (null or empty for none) and [defines]; null when a
/// file cannot be read. A review note's fingerprint is computed here too
/// ([netDesignNoteFingerprint], [netDesignFingerprintForApp]).
McpDesignFingerprint? netDesignFingerprintOf({
  required List<String> files,
  required String? top,
  required Map<String, String> defines,
}) {
  final text = StringBuffer();
  for (final file in files) {
    final List<int> bytes;
    try {
      bytes = File(file).readAsBytesSync();
    } on FileSystemException {
      return null;
    }
    text
      ..write(sha256.convert(bytes))
      ..write('  ')
      ..write(p.basename(file))
      ..write('\n');
  }
  text.write('top=${top ?? ''}\n');
  for (final name in defines.keys.toList()..sort()) {
    text.write('define $name=${defines[name]}\n');
  }
  return McpDesignFingerprint(
    scheme: kNetDesignFingerprintScheme,
    value: sha256.convert(utf8.encode(text.toString())).toString(),
  );
}

/// The review-note fingerprint ([netDesignNoteFingerprint]) of a design the
/// app opened from [anchor] (the file that names its notes folder) with
/// [sources] and [defines]; null when a file cannot be read or there is no
/// design. `netcrux add-note` stamps the same value and `netcrux notes`
/// compares against it, with or without `--top`.
///
/// A `.crux-project` manifest, a `.f` filelist or a Yosys JSON netlist is
/// resolved exactly as the command line resolves it. Notes compare on the
/// files, the defines and only the top a manifest declares: never a top
/// asked for. The app records the top it elaborated (a session or a restored
/// tab brings it back as if asked for), so including it would make the same
/// files a different design after a reopen.
Future<String?> netDesignFingerprintForApp({
  required String? anchor,
  required List<String> sources,
  required Map<String, String> defines,
}) async {
  if (anchor != null) {
    switch (netDesignFileKind(anchor)) {
      case NetDesignFileKind.manifest ||
          NetDesignFileKind.filelist ||
          NetDesignFileKind.netlist:
        try {
          return netDesignNoteFingerprint(
            await resolveNetDesign(<String>[anchor]),
          )?.value;
        } on NetDesignException {
          return null;
        }
      case NetDesignFileKind.liberty ||
          NetDesignFileKind.netcruxFile ||
          NetDesignFileKind.source:
        break;
    }
  }
  final files = <String>[
    for (final f in sources)
      if (!NetcruxProject.isLibertyPath(f)) f,
  ];
  if (files.isEmpty) return null;
  return netDesignFingerprintOf(
    files: files,
    top: null,
    defines: defines,
  )?.value;
}

/// The key a [NetDesignReader] holds [input]'s design under: its
/// [fingerprint] (the files' bytes, the top and the defines), and what the
/// fingerprint leaves out because it would tie the design to a place: each
/// file's full path and each include directory. Two copies of one source in
/// different directories, which can include different headers, are two
/// designs; so is one source read with another include directory.
@visibleForTesting
String netDesignHeldKey(
  NetDesignInput input,
  McpDesignFingerprint fingerprint,
) {
  final text = StringBuffer(fingerprint.value)..write('\n');
  for (final file in input.files) {
    text.write('file ${p.normalize(p.absolute(file))}\n');
  }
  for (final dir in input.project?.includePaths ?? const <String>[]) {
    text.write('include ${p.normalize(p.absolute(dir))}\n');
  }
  return sha256.convert(utf8.encode(text.toString())).toString();
}

/// The size and modification time of every file [model]'s `src` attributes
/// name that exists: the sources and every header Yosys read for them. A
/// relative path is taken from the current directory, as Yosys, run there,
/// wrote it.
Map<String, (int, DateTime)> _sourceStamps(NetlistModel model) {
  final paths = <String>{};
  void add(String? src) {
    for (final location in parseYosysSrc(src)) {
      paths.add(p.normalize(p.absolute(location.filePath)));
    }
  }

  for (final module in model.modules.values) {
    add(module.attributes['src']);
    for (final cell in module.cells.values) {
      add(cell.attributes['src']);
    }
    for (final net in module.nets.values) {
      add(net.attributes['src']);
    }
  }
  return <String, (int, DateTime)>{
    for (final path in paths) path: ?_stamp(path),
  };
}

(int, DateTime)? _stamp(String path) {
  final stat = FileStat.statSync(path);
  if (stat.type != FileSystemEntityType.file) return null;
  return (stat.size, stat.modified);
}

/// Whether every file in [stamps] is still the size and age it was.
bool _stampsHold(Map<String, (int, DateTime)> stamps) {
  for (final MapEntry(key: path, value: stamp) in stamps.entries) {
    if (_stamp(path) != stamp) return false;
  }
  return true;
}

// ── elaboration ─────────────────────────────────────────────────────────────

/// Runs Yosys for the headless commands. The default is the app's own
/// runner and probe, with the engine directories added to `PATH` as the app
/// adds them; a test gives its own.
abstract class NetElaborator {
  /// Whether Yosys can run, and which one.
  Future<YosysAvailability> probe();

  /// Whether this Yosys has the yosys-slang front end.
  Future<bool> probeSlang();

  /// Runs [request], bounded by [timeout] when given, leaving the netlist in
  /// a file the caller deletes.
  Future<YosysRunResult> run(
    YosysRunRequest request, {
    Duration? timeout,
    Future<void>? cancelSignal,
  });
}

/// The Yosys on `PATH` (and in the engine directories the app searches).
class SystemNetElaborator implements NetElaborator {
  /// The elaborator of the installed Yosys.
  SystemNetElaborator();

  final YosysAvailabilityService _availability = YosysAvailabilityService(
    runner: const PathAugmentingProcessRunner(),
  );

  final YosysRunner _runner = YosysRunner(
    processRunner: const PathAugmentingProcessRunner(),
  );

  @override
  Future<YosysAvailability> probe() => _availability.probe();

  @override
  Future<bool> probeSlang() => _availability.probeSlang();

  @override
  Future<YosysRunResult> run(
    YosysRunRequest request, {
    Duration? timeout,
    Future<void>? cancelSignal,
  }) => _runner.runKeepingJson(
    request,
    timeout: timeout,
    cancelSignal: cancelSignal,
  );
}

/// A design the reader or Yosys could not produce, by what went wrong.
sealed class NetDesignProblem {
  const NetDesignProblem();
}

/// No usable Yosys was found.
final class YosysUnavailable extends NetDesignProblem {
  /// The probe's [availability].
  const YosysUnavailable(this.availability);

  /// What the probe found.
  final YosysAvailability availability;
}

/// Yosys ran (or was asked to) and gave no netlist: [result] is a
/// [YosysRunFailure], a [YosysRunTimeout] or a [YosysRunCancelled].
final class YosysDidNotElaborate extends NetDesignProblem {
  /// The run's [result].
  const YosysDidNotElaborate(this.result);

  /// What the run returned.
  final YosysRunResult result;
}

/// The netlist document could not be read or parsed: the one the arguments
/// name ([fromYosys] false) or the one Yosys wrote ([fromYosys] true).
final class NetlistUnreadable extends NetDesignProblem {
  /// [file] could not be read, saying [message].
  const NetlistUnreadable(this.file, this.message, {required this.fromYosys});

  /// The netlist.
  final String file;

  /// Why.
  final String message;

  /// Whether Yosys wrote it.
  final bool fromYosys;
}

/// What a design problem means for a command: its outcome and the error
/// diagnostic that says why.
@immutable
class NetDesignFailure {
  /// A failure ending in [outcome], said by [diagnostic].
  const NetDesignFailure(this.outcome, this.diagnostic);

  /// How the command ends.
  final McpOutcome outcome;

  /// Why.
  final McpDiagnostic diagnostic;
}

/// Maps a design problem to how a command ends; [classifyNetDesignProblem]
/// unless a test proves that a broken mapping is caught.
typedef NetDesignProblemMap =
    NetDesignFailure Function(NetDesignProblem problem);

/// Maps what went wrong reading or elaborating a design to how the command
/// ends. Never an answer: a design that was not produced cannot be
/// described. A missing, failed or timed-out Yosys, or a Yosys netlist that
/// does not parse, is an `engine_error`; a request Yosys cannot be given (a
/// path with a quote) or a netlist file that is not a Yosys netlist is an
/// `input_error`. The mutation proof in `test/headless/design_failure_test.dart`
/// holds this to that.
NetDesignFailure classifyNetDesignProblem(NetDesignProblem problem) {
  NetDesignFailure engine(String code, String message, {String? fix}) =>
      NetDesignFailure(
        McpOutcome.engineError,
        McpDiagnostic.error(code, message, fix: fix),
      );
  switch (problem) {
    case YosysUnavailable(:final availability):
      return engine(
        'engine.missing',
        'Yosys is not available (${availability.unavailableReason ?? 'not '
                'found'})',
        fix:
            'install Yosys and put it on PATH, or give the design as a Yosys '
            'JSON netlist',
      );
    case YosysDidNotElaborate(:final result):
      switch (result) {
        case YosysRunTimeout(:final budget):
          return engine(
            'engine.timeout',
            'Yosys did not finish elaborating in ${budget.inSeconds} s',
          );
        case YosysRunCancelled():
          return engine('engine.cancelled', 'the elaboration was canceled');
        case YosysRunFailure(:final kind, :final exitCode, :final stderr):
          final detail = _firstErrorLine(stderr);
          switch (kind) {
            case YosysFailureKind.launch:
              return engine(
                'engine.missing',
                'Yosys could not be started${detail == null ? '' : ': '
                          '$detail'}',
                fix: 'install Yosys and put it on PATH',
              );
            case YosysFailureKind.invalidRequest:
              return NetDesignFailure(
                McpOutcome.inputError,
                McpDiagnostic.error(
                  'input.unusable',
                  'the design cannot be passed to Yosys'
                      '${detail == null ? '' : ': $detail'}',
                ),
              );
            case YosysFailureKind.outputUnreadable || YosysFailureKind.noOutput:
              return engine(
                'engine.failed',
                'Yosys gave no netlist${detail == null ? '' : ': $detail'}',
              );
            case YosysFailureKind.nonZeroExit:
              return engine(
                'engine.failed',
                'Yosys stopped with exit code $exitCode'
                    '${detail == null ? '' : ': $detail'}',
              );
          }
        case YosysRunSuccess():
          // Not a problem; no caller passes one.
          return engine('engine.failed', 'Yosys reported no problem');
      }
    case NetlistUnreadable(:final file, :final message, :final fromYosys):
      return fromYosys
          ? engine(
              'engine.failed',
              'the netlist Yosys wrote could not be read: $message',
            )
          : NetDesignFailure(
              McpOutcome.inputError,
              McpDiagnostic.error(
                'input.unreadable',
                '`$file` is not a readable Yosys JSON netlist: $message',
              ),
            );
  }
}

/// The first line of [stderr] that says `ERROR`, trimmed; else its last
/// non-empty line; null when it is empty.
String? _firstErrorLine(String stderr) {
  final lines = stderr
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return null;
  for (final line in lines) {
    if (line.contains('ERROR')) return line;
  }
  return lines.last;
}

/// An elaborated design, as a command reads it.
@immutable
class NetDesign {
  /// A design read from [input].
  const NetDesign({
    required this.model,
    required this.input,
    required this.engines,
    required this.fingerprint,
    required this.noteFingerprint,
    required this.linked,
    this.noLinkReason,
    this.warnings = const <McpDiagnostic>[],
  });

  /// Why [linked] is false, when a design the caller can change is the cause;
  /// null when [linked], and for a netlist that marks no top (its own
  /// warning says so).
  final NetNoLinkReason? noLinkReason;

  /// The netlist.
  final NetlistModel model;

  /// What the arguments named.
  final NetDesignInput input;

  /// The engines that ran: Yosys, or none for a netlist read from disk.
  final List<McpEngine> engines;

  /// The design's fingerprint.
  final McpDesignFingerprint? fingerprint;

  /// The fingerprint a review note about this design carries and is compared
  /// against ([netDesignNoteFingerprint]): the app's rule, which leaves out
  /// any top asked for.
  final McpDesignFingerprint? noteFingerprint;

  /// Whether locations carry a link.
  final bool linked;

  /// Warnings every document about this design carries.
  final List<McpDiagnostic> warnings;

  /// The file every location with a link names: the one its link opens.
  String get file => input.citation;

  /// The file a location without a link names for an element declared at
  /// [src]: the declaring source file where the design is source files
  /// ([NetDesignInput.citesDeclaringFile]), else [file].
  String fileDeclaring(McpSourceLocation? src) {
    if (src == null || !input.citesDeclaringFile) return file;
    return input.declaringFile(src.file) ?? file;
  }
}

/// Decides whether one source file given [top] carries links, from [autoTop],
/// the top that file elaborates to with no top given (null when it does not).
typedef NetLinksAtTop = bool Function(String top, String? autoTop);

/// Whether one source file given [top] carries links: only when [autoTop],
/// the top a link's elaboration of that file picks, is [top]. Then opening
/// the link reproduces the elaboration the answer came from.
bool netLinksAtTop(String top, String? autoTop) => autoTop == top;

/// Reads designs, holding the two most recently read for the life of the
/// process (an `mcp` server answers several calls about one design), keyed
/// by the fingerprint and the top.
class NetDesignReader {
  /// A reader running Yosys through [elaborator].
  ///
  /// [linksAtTop] decides whether one source file given a top carries links,
  /// from that top and the one the file elaborates to without it; it is
  /// replaceable for the mutation proof only.
  NetDesignReader({
    NetElaborator? elaborator,
    this.capacity = 2,
    @visibleForTesting this._linksAtTop = netLinksAtTop,
  }) : elaborator = elaborator ?? SystemNetElaborator();

  /// Runs Yosys.
  final NetElaborator elaborator;

  final NetLinksAtTop _linksAtTop;

  /// How many designs are held.
  final int capacity;

  final Map<String, NetDesign> _held = <String, NetDesign>{};

  /// For each design held that Yosys elaborated, the size and age of every
  /// file its `src` attributes name, headers included.
  final Map<String, Map<String, (int, DateTime)>> _stamps =
      <String, Map<String, (int, DateTime)>>{};

  /// The keys of the designs held, oldest first. For tests.
  @visibleForTesting
  List<String> get heldKeys => List<String>.unmodifiable(_held.keys);

  /// Reads [input]: the design, or the [NetDesignProblem] that kept it from
  /// being produced, and the engines that ran either way. Throws a
  /// [NetDesignException] when the design cannot be rooted at the top asked
  /// for.
  ///
  /// A design held is answered again only while every file Yosys read for
  /// it (each one its `src` attributes name, so a header pulled in with
  /// `include` too) keeps its size and modification time; otherwise it is
  /// elaborated again.
  Future<(NetDesign?, NetDesignProblem?, List<McpEngine>)> read(
    NetDesignInput input,
  ) async {
    final fingerprint = netDesignFingerprint(input);
    final key = fingerprint == null
        ? null
        : netDesignHeldKey(input, fingerprint);
    if (key != null) {
      final held = _held.remove(key);
      final stamps = _stamps.remove(key);
      if (held != null && (stamps == null || _stampsHold(stamps))) {
        _held[key] = held;
        if (stamps != null) _stamps[key] = stamps;
        return (held, null, held.engines);
      }
    }
    final NetlistModel model;
    final List<McpEngine> engines;
    final netlist = input.netlist;
    if (netlist != null) {
      try {
        final parsed = await parseNetlistFileWithBlackBoxesOnIsolate(netlist);
        model = parsed!.model;
      } on YosysJsonParseException catch (e) {
        return (
          null,
          NetlistUnreadable(netlist, e.message, fromYosys: false),
          const <McpEngine>[],
        );
      }
      engines = const <McpEngine>[];
    } else {
      final (elaborated, engine, problem) = await _elaborate(
        input.project!,
        libertyStubPath: input.libertyStubPath,
      );
      final ran = <McpEngine>[?engine];
      if (problem != null) return (null, problem, ran);
      model = elaborated!;
      engines = ran;
    }
    final NetlistModel rooted;
    bool linked;
    final List<McpDiagnostic> warnings;
    try {
      (rooted, linked, warnings) = _rootAt(model, input.top, input);
    } on NetDesignException catch (e) {
      throw NetDesignException(e.outcome, e.diagnostic, engines: engines);
    }
    final top = input.top;
    final project = input.project;
    var reason = linked ? null : input.noLinkReason;
    if (input.linkedAtItsOwnTop &&
        top != null &&
        project != null &&
        rooted.topModule?.name == top) {
      // What a link opens: the same file, elaborated with no top.
      linked = _linksAtTop(top, await _autoTop(project));
      reason = linked ? null : NetNoLinkReason.otherTop;
    }
    final design = NetDesign(
      model: rooted,
      input: input,
      engines: List<McpEngine>.unmodifiable(engines),
      fingerprint: fingerprint,
      noteFingerprint: netDesignNoteFingerprint(input),
      linked: linked,
      noLinkReason: reason,
      warnings: warnings,
    );
    if (key != null) {
      _held[key] = design;
      if (netlist == null) _stamps[key] = _sourceStamps(model);
      while (_held.length > capacity) {
        final oldest = _held.keys.first;
        _held.remove(oldest);
        _stamps.remove(oldest);
      }
    }
    return (design, null, design.engines);
  }

  /// The top [project]'s sources elaborate to with no top given, as the app
  /// elaborates a file a link opens; null when they do not elaborate that
  /// way. Neither held nor counted among the engines: it decides only whether
  /// the answer's locations carry links.
  Future<String?> _autoTop(NetcruxProject project) async {
    try {
      final (model, _, _) = await _elaborate(project.copyWith(topModule: ''));
      return model?.topModule?.name;
    } on Object {
      return null;
    }
  }

  Future<(NetlistModel?, McpEngine?, NetDesignProblem?)> _elaborate(
    NetcruxProject project, {
    String? libertyStubPath,
  }) async {
    final availability = await elaborator.probe();
    if (!availability.isAvailable) {
      return (null, null, YosysUnavailable(availability));
    }
    final engine = McpEngine(
      name: kYosysEngineName,
      version: _yosysVersion(availability.versionString ?? ''),
      path: engineDocumentPath(availability.executablePath),
    );
    final request = elaborationRequestFor(
      project,
      libertyStubPath: libertyStubPath,
    );
    const policy = DefaultElaborationTimeoutPolicy();
    final budget = policy.timeoutFor(await elaborationSizeOf(project));
    var result = await elaborator.run(request, timeout: budget);
    // The app reads a design again with yosys-slang when Yosys's own reader
    // stops in the design's sources; so does this. A stop in the generated
    // cell-library stubs is not one in the design's sources, as in the app.
    if (result is YosysRunFailure &&
        (svFrontendGapIn(result.stderr) != null ||
            builtInReaderStopped(
              result,
              request,
              generatedSources: <String>[?libertyStubPath],
            )) &&
        request.hasVerilogSources &&
        await elaborator.probeSlang()) {
      result = await elaborator.run(
        YosysRunRequest(
          sources: request.sources,
          topModule: request.topModule,
          defines: request.defines,
          includePaths: request.includePaths,
          extraCommands: request.extraCommands,
          vhdlStandard: request.vhdlStandard,
          vhdlTopUnit: request.vhdlTopUnit,
          frontend: YosysFrontend.slang,
          slangOptions: request.slangOptions,
          allowUndefinedModules: request.allowUndefinedModules,
        ),
        timeout: budget,
      );
    }
    if (result is! YosysRunSuccess) {
      return (null, engine, YosysDidNotElaborate(result));
    }
    final path = result.jsonPath;
    try {
      final model = path != null
          ? await parseNetlistFileOnIsolate(path)
          : await parseNetlistOnIsolate(result.rawJson);
      return (model, engine, null);
    } on YosysJsonParseException catch (e) {
      return (
        null,
        engine,
        NetlistUnreadable(path ?? 'yosys output', e.message, fromYosys: true),
      );
    } finally {
      if (path != null) {
        try {
          File(path).deleteSync();
        } on FileSystemException {
          // Already gone.
        }
      }
    }
  }
}

/// The version in a `yosys -V` banner (`Yosys 0.58+12 (git sha1 ...)` gives
/// `0.58+12`); the banner itself when it has no such word.
String _yosysVersion(String banner) {
  final match = RegExp(r'^Yosys\s+(\S+)').firstMatch(banner.trim());
  return match?.group(1) ?? banner.trim();
}

/// [model] rooted at [top]: the model itself, whether a link can place a
/// name in it, and any warning. Throws a [NetDesignException] when [top]
/// cannot be the root, or no root is known.
(NetlistModel, bool, List<McpDiagnostic>) _rootAt(
  NetlistModel model,
  String? top,
  NetDesignInput input,
) {
  final marked = model.topModule;
  if (top == null) {
    if (marked == null) {
      throw _input(
        'design.no_top',
        'no module of the design is marked as its top',
        fix: 'give the top module with --top',
      );
    }
    return (model, input.linked, const <McpDiagnostic>[]);
  }
  if (!model.modules.containsKey(top)) {
    throw _input(
      'design.top_not_found',
      'the design has no module `$top`',
      fix:
          'find its modules with `netcrux search <design> "*" --glob --kind '
          'module`',
    );
  }
  if (marked != null) {
    if (marked.name == top) {
      return (model, input.linked, const <McpDiagnostic>[]);
    }
    throw _input(
      'design.top_mismatch',
      'the netlist marks `${marked.name}` as its top, not `$top`',
      fix: 'leave out --top, or give --top ${marked.name}',
    );
  }
  // A netlist that marks no top: rooted here at the module asked for. The
  // app roots a link's name at the netlist's own top, which this one lacks,
  // so no location can carry a link.
  final rooted = model.copyWith(
    modules: <String, Module>{
      for (final entry in model.modules.entries)
        entry.key: entry.key == top
            ? entry.value.copyWith(
                attributes: <String, String>{
                  ...entry.value.attributes,
                  'top': '1',
                },
              )
            : entry.value,
    },
  );
  return (
    rooted,
    false,
    const <McpDiagnostic>[
      McpDiagnostic.warning(
        'link.unavailable',
        'the netlist marks no top module, so NetCrux cannot place a name in '
            'it from a link; locations carry no link',
      ),
    ],
  );
}
