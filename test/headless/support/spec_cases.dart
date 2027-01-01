// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The cases of `spec/mcp/cases.json`, run through either door: the
/// `netcrux <command> ... --json` command line and the `netcrux mcp` tool of
/// the same name.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crux_mcp/crux_mcp.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/headless/render_command.dart';
import 'package:netcrux/services/layout/elk_layout_core.dart';
import 'package:path/path.dart' as p;

import 'fake_elaborator.dart';

/// What the stand-in layout engine of an `"elk": "missing"` case throws:
/// what `NativeElkSolver.open` throws when the library is not installed,
/// with one fixed file name and path, so the golden reads the same on every
/// platform.
const LayoutException kMissingLayoutLibrary = LayoutException(
  'the layout engine library libelk_ffi.so could not be loaded: Invalid '
  'argument(s): not found at /fake/lib/libelk_ffi.so',
  kind: LayoutFailureKind.engineUnavailable,
  engineFile: 'libelk_ffi.so',
);

/// One case: a tool, its MCP arguments, and its golden document.
class SpecCase {
  SpecCase._(
    this.golden,
    this.tool,
    this.arguments,
    this.door,
    this.yosys,
    this.elk,
  );

  factory SpecCase._fromJson(Map<String, Object?> json) => SpecCase._(
    json['golden']! as String,
    json['tool']! as String,
    json['arguments']! as Map<String, Object?>,
    json['door'] as String? ?? 'both',
    json['yosys'] as String? ?? 'counter',
    json['elk'] as String? ?? 'native',
  );

  /// The golden's path under `spec/mcp/goldens/`.
  final String golden;

  /// The tool. It is also the command, except `add_note`, which runs
  /// `add-note`.
  final String tool;

  /// The `tools/call` arguments; paths are relative to the root.
  final Map<String, Object?> arguments;

  /// `both` when the command line can be given the same arguments; `mcp`
  /// when only the server answers (its own argument and confinement checks).
  final String door;

  /// What the stand-in Yosys does for sources: `counter` elaborates them
  /// into `counter.json`, `fails` stops with a syntax error, `missing` is
  /// not installed.
  final String yosys;

  /// What `render`'s layout engine does: `native` opens the real library;
  /// `missing` is a stand-in whose library is not installed
  /// ([kMissingLayoutLibrary]).
  final String elk;

  @override
  String toString() => golden;
}

/// [text], a JSON document a tool wrote, with [root] (plain and
/// percent-encoded) written as the goldens write it ([goldenRoot]).
///
/// On a POSIX host the root appears verbatim. On Windows it is `D:\a\...`,
/// which JSON writes as `D:\\a\\...`, and every path under it joins with `\`,
/// so the goldens' `/spec/fixtures/x.json` reads
/// `D:\\a\\...\\spec/fixtures\\x.json` there: the same file, spelled by the
/// host. [windows] says which spelling to undo (the host's by default); it is
/// a parameter so a test can prove the Windows case on any machine.
String normalizeSpecRoot(
  String text, {
  required String root,
  required String goldenRoot,
  bool? windows,
}) {
  final encoded = text.replaceAll(
    mcpPercentEncode(root),
    mcpPercentEncode(goldenRoot),
  );
  if (!(windows ?? Platform.isWindows)) {
    return encoded.replaceAll(root, goldenRoot);
  }
  // The root as the host's file system spells it once a path has been
  // resolved through it (a project's netlist): every separator `\`, where
  // [root] itself, from `p.absolute` of a relative path, keeps the `/` it was
  // given.
  final slashed = root.replaceAll(r'\', '/');
  final native = slashed.replaceAll('/', r'\');
  return encoded
      // A link's `file=` value is percent-encoded whole, every byte, so the
      // `\` that Windows joins below the root is `%5C` there.
      .replaceAllMapped(
        RegExp(r'file=[^&"\s]*'),
        (m) => m[0]!.replaceAll(RegExp('%5C', caseSensitive: false), '%2F'),
      )
      .replaceAll(mcpPercentEncode(slashed), mcpPercentEncode(goldenRoot))
      .replaceAll(native.replaceAll(r'\', r'\\'), goldenRoot)
      .replaceAll(root.replaceAll(r'\', r'\\'), goldenRoot)
      .replaceAll(slashed, goldenRoot)
      .replaceAll(native, goldenRoot)
      .replaceAll(root, goldenRoot)
      .replaceAll(r'\\', '/');
}

/// `spec/mcp/cases.json`, read from the package root.
class SpecCases {
  SpecCases._(this.root, this.goldenRoot, this.goldenVersion, this.cases);

  /// Loads the cases.
  factory SpecCases.load() {
    final json =
        jsonDecode(File('spec/mcp/cases.json').readAsStringSync())
            as Map<String, Object?>;
    return SpecCases._(
      p.absolute(json['root']! as String),
      json['golden_root']! as String,
      json['golden_version']! as String,
      <SpecCase>[
        for (final c in json['cases']! as List<Object?>)
          SpecCase._fromJson(c! as Map<String, Object?>),
      ],
    );
  }

  /// The server's root, absolute on this machine.
  final String root;

  /// What the root reads as in a golden.
  final String goldenRoot;

  /// The program version a golden names.
  final String goldenVersion;

  /// Every case.
  final List<SpecCase> cases;

  /// [text] with this machine's root, plain and percent-encoded, written as
  /// the goldens write it.
  String normalize(String text) =>
      normalizeSpecRoot(text, root: root, goldenRoot: goldenRoot);

  /// The golden document of [c], as written.
  String golden(SpecCase c) =>
      File(p.join('spec', 'mcp', 'goldens', c.golden)).readAsStringSync();

  /// The stand-in Yosys [c] names.
  FakeElaborator elaborator(SpecCase c) => switch (c.yosys) {
    'fails' => FakeElaborator.failing(),
    'missing' => FakeElaborator(
      FakeElaborator.failing().result,
      available: false,
    ),
    _ => FakeElaborator.writing(p.join(root, 'counter.json')),
  };

  /// A command line for [c]: the program the goldens name, and the Yosys
  /// [c] names.
  NetCruxCli cli(SpecCase c, {McpProgram? program}) => NetCruxCli(
    program: program ?? McpProgram(name: 'netcrux', version: goldenVersion),
    reader: NetDesignReader(elaborator: elaborator(c)),
    telemetry: () => null,
    commands: c.elk == 'missing'
        ? <NetCommand>[
            for (final command in openCoreNetCommands())
              if (command.name == 'render')
                RenderCommand(solver: () => throw kMissingLayoutLibrary)
              else
                command,
          ]
        : null,
  );

  /// What the `netcrux mcp` tool answers for [c]: the decoded tool result.
  Future<Map<String, Object?>> callTool(NetCruxCli cli, SpecCase c) async {
    final server = cli.server(root: root);
    final line = await server.handleLine(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': <String, Object?>{'name': c.tool, 'arguments': c.arguments},
      }),
    );
    final reply = jsonDecode(line!) as Map<String, Object?>;
    return reply['result']! as Map<String, Object?>;
  }

  /// The command line [c]'s arguments become, as the server builds it.
  List<String> argv(NetCruxCli cli, SpecCase c) {
    // By the tool's name: `add_note` runs the `add-note` command.
    final tool = cli.commands.firstWhere((x) => x.tool.name == c.tool).tool;
    final checked = tool.check(c.arguments, Confinement(root));
    if (checked is! McpArguments) {
      throw StateError('$c: the arguments are refused; use door "mcp"');
    }
    return <String>[tool.command, ...checked.argv, '--json'];
  }

  /// What `netcrux <argv>` writes on stdout, and its exit code.
  Future<(String, int)> runCommandLine(
    NetCruxCli cli,
    List<String> argv,
  ) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await cli.run(argv, out: out, err: err);
    return (out.toString(), code);
  }
}
