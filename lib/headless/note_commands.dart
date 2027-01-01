// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The headless `notes` and `add-note` subcommands: a design's review notes
/// kept beside it (`<design>.netcrux-notes/`), listed with their status
/// against the design, and a note or a reply added. Each is the `netcrux mcp`
/// tool of the same name (`add_note` runs `add-note`).
///
/// `add-note` is the one command of the server that writes, and it writes
/// only the design's notes folder: the folder and one note file in it.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:crux_annotations/crux_annotations_core.dart';
import 'package:crux_mcp/crux_mcp.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/domain/models/annotation_target.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/headless/net_design.dart';
import 'package:netcrux/services/annotations/annotation_drift.dart';
import 'package:netcrux/services/notes/review_notes_folder.dart';
import 'package:netcrux/services/remote/cxp/cxp_design_names.dart';

/// The `status` word of a note in a `notes` document for [status], the
/// note's status against the design as [annotationStatusInDesign] gives it:
/// `anchored` (its element is there and agrees with its witness, or there is
/// none to compare), `drifted`, `missing` (the element is gone: the note is
/// kept and listed, never dropped), `scope` (a note on a whole scope).
String reviewNoteStatusWord(CruxAnnotationStatus status) => switch (status) {
  CruxAnnotationStatus.resolved => 'anchored',
  CruxAnnotationStatus.drifted => 'drifted',
  CruxAnnotationStatus.unresolved => 'missing',
  CruxAnnotationStatus.unanchoredToRow => 'scope',
  // Only a canvas has a scope on screen; a design read whole has none.
  CruxAnnotationStatus.orphaned => 'anchored',
};

/// The open-core note commands, in listing order. [tempSuffix] is
/// [AddNoteCommand]'s, for tests.
List<NetCommand> openCoreNoteCommands({
  DateTime Function()? clock,
  @visibleForTesting String Function()? tempSuffix,
}) => <NetCommand>[
  NotesCommand(),
  AddNoteCommand(clock: clock, tempSuffix: tempSuffix),
];

/// The check `notes` and `add_note` run before the command: the design's
/// files, as every tool's, then the notes folder, which must resolve inside
/// the root too (a folder that is a symbolic link out of it is refused).
Future<RefusedPath?> checkReviewNotesFiles(
  McpArguments arguments,
  Confinement confinement,
) async {
  final design = await checkNetDesignFiles(arguments, confinement);
  if (design != null) return design;
  final files = <String>[
    for (final d
        in (arguments.values['design'] as List<Object?>?) ?? const <Object?>[])
      d! as String,
  ];
  final anchor = reviewNotesAnchorForArguments(files);
  if (anchor == null) return null;
  final folder = reviewNotesFolderFor(anchor);
  return switch (confinement.confine(folder)) {
    ConfinedPath() => null,
    RefusedPath(:final message) => RefusedPath('design', message),
  };
}

/// The notes folder of the design [args] name. Asked only after the design
/// opened: the open refuses, with its document, every design that names no
/// folder (Liberty libraries only), so the refusal here is a backstop.
String _folderOf(ArgResults args, {int trailing = 0}) {
  final anchor = reviewNotesAnchorForArguments(
    netDesignArguments(args, trailing: trailing),
  );
  if (anchor == null) {
    throw const NetUsageException(
      'give at least one design file that is not a Liberty library',
    );
  }
  return reviewNotesFolderFor(anchor);
}

String _time(int millis) =>
    DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true).toIso8601String();

/// The hierarchical name of [note]'s element at the first instance of its
/// module in [model] (the top first), and its location; nulls when the
/// element is a scope, a pin, or not in the design.
(String?, McpElementLocation?) _place(
  Annotation note,
  NetDesign design,
  NetLocations locations,
) {
  final model = design.model;
  if (note.targetKind == AnnotationTargetKind.scope) {
    return (note.targetId, null);
  }
  final home = annotationHomeModule(model, note, null);
  if (home == null) return (null, null);
  HierarchyNode? scope;
  for (final s in netScopes(model)) {
    if (s.moduleName == home) {
      scope = s;
      break;
    }
  }
  final module = model.modules[home];
  if (scope == null || module == null) return (null, null);
  final scopePath = scope.canonicalPath(model);
  switch (note.targetKind) {
    case AnnotationTargetKind.cell:
      final cell = module.cells[note.targetId];
      if (cell == null) return (null, null);
      final path = '$scopePath.${cell.name}';
      return (
        path,
        locations.element(
          McpElementKind.cell,
          path,
          home,
          src: cell.attributes['src'],
        ),
      );
    case AnnotationTargetKind.net:
      final bit = netIdOfEdgeId(note.targetId);
      if (bit == null) return (null, null);
      final path = NetBitNames(module, scopePath).text(<BitRef>[NetBit(bit)]);
      if (path.startsWith(r'$')) return (null, null);
      final net = findNetNamed(module, path.substring(scopePath.length + 1));
      return (
        path,
        locations.element(
          McpElementKind.net,
          path,
          home,
          src: net?.attributes['src'],
        ),
      );
    case AnnotationTargetKind.boundaryPort:
      final name = note.targetId.startsWith('port:')
          ? note.targetId.substring('port:'.length)
          : note.targetId;
      if (!module.ports.containsKey(name)) return (null, null);
      final path = '$scopePath.$name';
      return (
        path,
        locations.element(
          McpElementKind.net,
          path,
          home,
          src: module.nets[name]?.attributes['src'],
        ),
      );
    case AnnotationTargetKind.port || AnnotationTargetKind.scope:
      return (null, null);
  }
}

/// [note] as a `notes` document lists it.
Map<String, Object?> reviewNoteJson(
  Annotation note,
  NetDesign design,
  NetLocations locations,
) {
  final (name, location) = _place(note, design, locations);
  final fingerprint = note.designFingerprint;
  final bit = note.targetKind == AnnotationTargetKind.net
      ? netIdOfEdgeId(note.targetId)
      : null;
  return <String, Object?>{
    'id': note.id,
    'target': <String, Object?>{
      'kind': note.targetKind.name,
      'id': note.targetId,
      'module': note.moduleName,
      'bit': bit,
    },
    'name': name,
    'title': note.title,
    'text': note.body,
    'author': note.author,
    'created': _time(note.createdAtMillis),
    'updated': _time(note.updatedAtMillis),
    'resolved': note.threadResolved,
    'replies': <Object?>[
      for (final r in note.replies)
        <String, Object?>{
          'author': r.author,
          'time': _time(r.createdAtMillis),
          'text': r.text,
        },
    ],
    'status': reviewNoteStatusWord(
      annotationStatusInDesign(note, design.model),
    ),
    'same_design': fingerprint == null || design.noteFingerprint == null
        ? null
        : fingerprint == design.noteFingerprint!.value,
    'location': location?.toJson(),
  };
}

List<McpDiagnostic> _problemWarnings(ReviewNotesReading reading) =>
    <McpDiagnostic>[
      for (final problem in reading.problems)
        McpDiagnostic.warning(
          'notes.unreadable',
          '${problem.describe()}; the note in it is not listed',
          fix: 'fix the file; it is left as it is',
        ),
    ];

String _describeNote(Map<String, Object?> n) {
  final target = n['name'] ?? (n['target']! as Map<String, Object?>)['id'];
  final replies = (n['replies']! as List<Object?>).length;
  final title = n['title'] ?? (n['text']! as String).split('\n').first;
  final state = n['resolved'] == true ? 'resolved' : 'open';
  return '${n['id']}  ${n['status']}  $target  $title  '
      '($state, $replies ${replies == 1 ? 'reply' : 'replies'})';
}

// ── notes ───────────────────────────────────────────────────────────────────

/// The most notes one `notes` document lists.
const int kNotesListLimit = 500;

/// `netcrux notes <design>...`: the review notes kept beside a design.
class NotesCommand extends NetCommand {
  @override
  String get name => 'notes';

  @override
  String get summary =>
      'List the review notes kept beside a design, each with its replies '
      'and whether its element is still there.';

  @override
  String get invocation =>
      'netcrux notes <design>... [--top <module>] [--open] [--json]';

  @override
  late final McpTool tool = McpTool(
    name: 'notes',
    description:
        'List the review notes kept beside a design, with replies, and '
        "whether each note's element is still in the design.",
    fields: const <McpField>[
      kNetDesignField,
      kNetTopField,
      McpField('open', kind: McpFieldKind.boolean, flag: '--open'),
    ],
    required: const <String>['design'],
    checkNamedFiles: checkReviewNotesFiles,
  );

  @override
  void addFlags(ArgParser parser) {
    addNetTopFlag(parser);
    parser.addFlag(
      'open',
      negatable: false,
      help: 'Only notes whose thread is open (not resolved).',
    );
  }

  @override
  Future<McpDocument> run(NetCommandContext context, ArgResults args) async {
    final (design, failed) = await openNetDesignForCommand(
      context,
      name,
      args,
    );
    if (failed != null) return failed;
    final folder = _folderOf(args);
    final reading = readReviewNotesFolder(folder);
    final onlyOpen = args.flag('open');
    final listed = <Annotation>[
      for (final n in reading.notes)
        if (!onlyOpen || n.isOpenThread) n,
    ];
    final locations = NetLocations(design!);
    final kept = listed.take(kNotesListLimit).toList();
    return netAnswer(
      context,
      name,
      design,
      <String, Object?>{
        'folder': folder,
        'exists': reading.exists,
        'total': listed.length,
        'open': reading.notes.where((n) => n.isOpenThread).length,
        'returned': kept.length,
        'truncated': kept.length < listed.length,
        'notes': <Object?>[
          for (final n in kept) reviewNoteJson(n, design, locations),
        ],
      },
      diagnostics: <McpDiagnostic>[
        ..._problemWarnings(reading),
        ...locations.warnings,
      ],
    );
  }

  @override
  List<String> describe(Map<String, Object?> body) {
    final notes = (body['notes']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final footer =
        '${body['returned']} of ${body['total']} notes, ${body['open']} '
        'open, in ${body['folder']}';
    return <String>[...notes.map(_describeNote), footer];
  }
}

// ── add-note ────────────────────────────────────────────────────────────────

/// `netcrux add-note`: a new note on a cell or net (`--target`), or a reply
/// to a note (`--reply-to`), written into the design's notes folder.
class AddNoteCommand extends NetCommand {
  /// The command, reading the time from [clock] (the system clock by
  /// default). [tempSuffix] names the temporary file of the write
  /// ([writeReviewNote]), for tests.
  AddNoteCommand({
    DateTime Function()? clock,
    @visibleForTesting this._tempSuffix,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final String Function()? _tempSuffix;

  @override
  String get name => 'add-note';

  @override
  String get summary =>
      'Write a review note on a cell or net, or a reply to a note, into the '
      "design's notes folder.";

  @override
  String get invocation =>
      'netcrux add-note <design>... --text <text> '
      '(--target <name> | --reply-to <id>) [--author <name>] '
      '[--title <title>] [--top <module>] [--json]';

  @override
  late final McpTool tool = McpTool(
    name: 'add_note',
    command: 'add-note',
    description:
        'Write a review note on a cell or net (target), or a reply to a note '
        "(reply_to), for a person to read. Writes only the design's notes "
        'folder and names the file.',
    fields: const <McpField>[
      kNetDesignField,
      kNetTopField,
      McpField(
        'target',
        kind: McpFieldKind.text,
        flag: '--target',
        description: 'Hierarchical cell or net name; a bus needs a bit.',
      ),
      McpField('reply_to', kind: McpFieldKind.text, flag: '--reply-to'),
      McpField('text', kind: McpFieldKind.prose, flag: '--text'),
      McpField('author', kind: McpFieldKind.text, flag: '--author'),
      McpField('title', kind: McpFieldKind.prose, flag: '--title'),
    ],
    required: const <String>['design', 'text'],
    checkNamedFiles: checkReviewNotesFiles,
  );

  @override
  void addFlags(ArgParser parser) {
    addNetTopFlag(parser);
    parser
      ..addOption('text', help: 'The note or reply, in Markdown.')
      ..addOption(
        'target',
        help:
            'The cell or net the note is on, by hierarchical name; a net of '
            'more than one bit with its bit (`top.u.data[3]`).',
        valueHelp: 'name',
      )
      ..addOption(
        'reply-to',
        help: 'The id of the note to reply to.',
        valueHelp: 'id',
      )
      ..addOption('author', help: 'The name to sign with.', valueHelp: 'name')
      ..addOption('title', help: "A new note's one-line title.");
  }

  McpDocument _fail(
    NetCommandContext context,
    NetDesign design,
    String code,
    String message, {
    String? fix,
    List<McpDiagnostic> before = const <McpDiagnostic>[],
  }) => McpDocument(
    tool: context.program,
    command: name,
    outcome: McpOutcome.inputError,
    engines: design.engines,
    design: design.fingerprint,
    diagnostics: <McpDiagnostic>[
      ...design.warnings,
      ...before,
      McpDiagnostic.error(code, message, fix: fix),
    ],
  );

  @override
  Future<McpDocument> run(NetCommandContext context, ArgResults args) async {
    final text = args.option('text');
    if (text == null || text.trim().isEmpty) {
      throw const NetUsageException('give the note with --text');
    }
    final target = args.option('target');
    final replyTo = args.option('reply-to');
    if ((target == null) == (replyTo == null)) {
      throw const NetUsageException(
        'give either --target for a new note or --reply-to for a reply',
      );
    }
    if (replyTo != null && args.option('title') != null) {
      throw const NetUsageException('a reply has no --title');
    }
    final author = args.option('author');
    final title = normalizeAnnotationTitle(args.option('title'));
    final (design, failed) = await openNetDesignForCommand(
      context,
      name,
      args,
    );
    if (failed != null) return failed;
    final folder = _folderOf(args);
    final now = _clock().toUtc().millisecondsSinceEpoch;
    final reading = readReviewNotesFolder(folder);
    final Annotation note;
    int? replyIndex;
    if (replyTo != null) {
      final problem = reading.problems
          .where((p) => p.noteId == replyTo)
          .firstOrNull;
      if (problem != null) {
        return _fail(
          context,
          design!,
          'note.unreadable',
          '${problem.describe()}; a reply would overwrite it',
          fix: 'fix the file first',
        );
      }
      final existing = reading.notes.where((n) => n.id == replyTo).firstOrNull;
      if (existing == null) {
        return _fail(
          context,
          design!,
          'note.not_found',
          'the notes folder has no note `$replyTo`',
          fix: 'find its id with `netcrux notes`',
        );
      }
      replyIndex = existing.replies.length;
      note = existing.copyWith(
        replies: <AnnotationReply>[
          ...existing.replies,
          AnnotationReply(createdAtMillis: now, text: text, author: author),
        ],
      );
    } else {
      final found = _resolveTarget(design!.model, target!);
      switch (found) {
        case _TargetRefused(:final code, :final message, :final fix):
          return _fail(context, design, code, message, fix: fix);
        case _TargetFound(:final kind, :final id, :final module):
          note = Annotation(
            id: _freshId(folder, now, reading),
            targetKind: kind,
            targetId: id,
            moduleName: module,
            title: title,
            body: text,
            author: author,
            createdAtMillis: now,
            updatedAtMillis: now,
            witness: readStructuralWitness(
              design.model.modules[module]!,
              kind: kind,
              targetId: id,
            ),
            designFingerprint: design.noteFingerprint?.value,
          );
      }
    }
    final String written;
    try {
      // A reply keeps what the file holds that this version does not write.
      written = writeReviewNote(
        folder,
        note,
        over: reading.texts[note.id],
        tempSuffix: _tempSuffix,
      );
    } on FileSystemException catch (e) {
      return _fail(
        context,
        design!,
        'notes.write_failed',
        'could not write `${reviewNoteFile(folder, note.id)}`: ${e.message}',
      );
    }
    final locations = NetLocations(design!);
    return netAnswer(
      context,
      name,
      design,
      <String, Object?>{
        'folder': folder,
        'written': written,
        'reply': replyIndex,
        'note': reviewNoteJson(note, design, locations),
      },
      diagnostics: locations.warnings,
    );
  }

  /// `an-<ms>-<n>`, the app's id form, with the least `n` no note of the
  /// folder has.
  static String _freshId(String folder, int now, ReviewNotesReading reading) {
    final taken = <String>{
      for (final n in reading.notes) n.id,
      for (final p in reading.problems) p.noteId,
    };
    for (var n = 0; ; n++) {
      final id = 'an-$now-$n';
      if (taken.contains(id)) continue;
      if (File(reviewNoteFile(folder, id)).existsSync()) continue;
      return id;
    }
  }

  @override
  List<String> describe(Map<String, Object?> body) {
    final id = (body['note']! as Map<String, Object?>)['id'];
    final reply = body['reply'];
    final head = reply == null
        ? 'wrote note $id'
        : 'wrote reply $reply to note $id';
    return <String>[head, '  ${body['written']}'];
  }
}

sealed class _Target {
  const _Target();
}

final class _TargetFound extends _Target {
  const _TargetFound(this.kind, this.id, this.module);
  final AnnotationTargetKind kind;
  final String id;
  final String module;
}

final class _TargetRefused extends _Target {
  const _TargetRefused(this.code, this.message, {this.fix});
  final String code;
  final String message;
  final String? fix;
}

/// The element [name] names, as an annotation target: a cell, or one bit of
/// a net (the schematic's first edge of that bit), read by the rule every
/// command reads names with ([findNetElement]).
_Target _resolveTarget(NetlistModel model, String name) {
  final found = findNetElement(model, name);
  if (found == null) {
    return _TargetRefused(
      'target.not_found',
      'the design has no cell or net `$name`',
      fix: 'find its full name with `netcrux search`',
    );
  }
  final module = found.scope.resolve(model)!;
  if (found.isCell) {
    return _TargetFound(AnnotationTargetKind.cell, found.leaf, module.name);
  }
  final net = findNetNamed(module, found.leaf)!;
  final select = RegExp(r'\[(\d+)\]$').firstMatch(found.leaf);
  final int position;
  if (found.leaf != net.name && select != null) {
    final at = net.positionOf(int.parse(select.group(1)!));
    if (at == null) {
      return _TargetRefused(
        'target.not_found',
        '`${net.name}` has no bit ${select.group(1)}',
        fix: 'its range is ${net.declaredRange}',
      );
    }
    position = at;
  } else if (found.leaf != net.name) {
    return _TargetRefused(
      'net.bit',
      'a note is on one bit; `$name` names a slice',
      fix: 'name one bit, such as `${net.name}[${net.hdlIndex(0)}]`',
    );
  } else if (net.bits.length != 1) {
    return _TargetRefused(
      'net.bit',
      'a note is on one bit; `$name` has ${net.bits.length}',
      fix: 'name one bit, such as `$name[${net.hdlIndex(0)}]`',
    );
  } else {
    position = 0;
  }
  final bit = net.bits[position];
  if (bit is! NetBit) {
    return _TargetRefused(
      'net.bit',
      'that bit of `${net.name}` is a constant, not a net',
    );
  }
  return _TargetFound(
    AnnotationTargetKind.net,
    netEdgeId(bit.netId, 0),
    module.name,
  );
}
