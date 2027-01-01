// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// `netcrux render`: a cone, net or instance of a design, or a whole scope,
/// drawn to an SVG file as the app draws it, with no window.
///
/// The drawing is the app's: the schematic graph of `SchematicGraphBuilder`,
/// the layout the canvas solves (the native engine, `elk_ffi`, opened from
/// `lib/` beside the binary), and the exporter behind the app's Export as
/// SVG. A cone is the app's cone view, the same walk and the same part laid
/// out alone. No PNG: a raster made without the app's painter would differ
/// from the app's, so the command writes SVG only.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:crux_mcp/crux_mcp.dart';
import 'package:netcrux/domain/interfaces/cone_of_influence_service.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/netlist/bit_ref.dart';
import 'package:netcrux/domain/models/netlist/hierarchy_node.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/domain/models/schematic/schematic_graph.dart';
import 'package:netcrux/domain/models/schematic/scope_layout_gate.dart';
import 'package:netcrux/domain/models/selection/selected_element.dart';
import 'package:netcrux/domain/models/trace/cone_view.dart';
import 'package:netcrux/domain/models/trace/trace_overlay.dart';
import 'package:netcrux/domain/models/trace/trace_palette.dart';
import 'package:netcrux/headless/net_commands.dart';
import 'package:netcrux/services/export/scope_render.dart';
import 'package:netcrux/services/export/svg_exporter.dart';
import 'package:netcrux/services/layout/elk_layout_core.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:netcrux/services/overlay/net_overlay_file.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';
import 'package:netcrux/services/remote/cxp/cxp_design_names.dart';
import 'package:netcrux/services/schematic/cone_membership.dart';
import 'package:netcrux/services/schematic/schematic_graph_builder.dart';
import 'package:path/path.dart' as p;

/// `render --direction`: the values.
const List<String> kRenderDirections = <String>['fanin', 'fanout', 'both'];

/// `render --theme`: the values.
const List<String> kRenderThemes = <String>['dark', 'light'];

/// `render --fanout-group`: the values, and the grouping each names.
const Map<String, FanoutGroupBy> kRenderFanoutGroups = <String, FanoutGroupBy>{
  'cell-type': FanoutGroupBy.cellType,
  'module': FanoutGroupBy.module,
  'pin-role': FanoutGroupBy.pinRole,
};

/// `render --depth`: the most levels a cone walks. The open core's cone
/// views are depth-limited; this is the deepest the app offers
/// ([kConeViewDepths]).
const int kRenderDepthMax = 8;

/// One thing `render` draws: a cone, a net, an instance, or a whole scope.
enum RenderTargetKind {
  /// The cone of a cell, pin, net or module port.
  cone,

  /// A net: its driver and its loads.
  net,

  /// An instance: the cell and its neighbours one step each way.
  instance,

  /// A whole scope, when no other target is given.
  scope,
}

/// Opens the layout engine. [openRenderSolver] unless a test gives another.
typedef RenderSolverFactory = ElkSolver Function();

/// The layout engine as the command line opens it: a compiled binary loads
/// only the library in its bundle's `lib/`, by absolute path, never one the
/// loader would find in the working directory
/// ([NativeElkSolver.open] with `commandLine`).
ElkSolver openRenderSolver() => NativeElkSolver.open(commandLine: true);

/// `netcrux render <design>... --svg <file>`: draws cones, nets and
/// instances of a design, or a whole scope, to an SVG file.
class RenderCommand extends NetCommand {
  /// The command, laying out with the solver [solver] makes.
  RenderCommand({RenderSolverFactory? solver})
    : _solver = solver ?? openRenderSolver;

  final RenderSolverFactory _solver;

  @override
  String get name => 'render';

  @override
  String get summary =>
      'Draw a cone, net or instance of a design, or a whole scope, to an SVG '
      'file as the app draws it.';

  @override
  String get invocation =>
      'netcrux render <design>... --svg <file> [--cone <name>]... '
      '[--net <name>]... [--instance <path>]... '
      '[--direction fanin|fanout|both] [--depth <n>] [--scope <path>] '
      '[--liberty <file>]... [--fanout-limit <n>] '
      '[--fanout-group cell-type|module|pin-role] [--theme dark|light] '
      '[--overlay <file>]... '
      '[--title <text>] [--caption <text>] [--legend] [--top <module>] '
      '[--json]';

  @override
  late final McpTool tool = McpTool(
    name: 'render',
    // Short, and its fields undescribed: NetCrux's server definitions are
    // held to kNetCruxMcpServerDefinitionCeiling (the suite's MCP definition
    // budget, held by crux_mcp's budget check), which the Pro edition's
    // server, with its two tools and the note tools, nearly fills. The
    // command's help says the rest.
    description: 'Draw cones, nets or instances to an SVG.',
    fields: const <McpField>[
      McpField('design', kind: McpFieldKind.path, many: true),
      McpField('top', kind: McpFieldKind.text, flag: '--top'),
      McpField('cone', kind: McpFieldKind.text, flag: '--cone', many: true),
      McpField('net', kind: McpFieldKind.text, flag: '--net', many: true),
      McpField(
        'instance',
        kind: McpFieldKind.text,
        flag: '--instance',
        many: true,
      ),
      McpField('svg', kind: McpFieldKind.path, flag: '--svg'),
      // One overlay file; the command line repeats --overlay.
      McpField('overlay', kind: McpFieldKind.path, flag: '--overlay'),
    ],
    required: const <String>['design', 'svg'],
    checkNamedFiles: checkNetDesignFiles,
  );

  @override
  void addFlags(ArgParser parser) {
    addNetTopFlag(parser);
    parser
      ..addOption(
        'svg',
        help: 'The SVG file to write. Its directory is made when missing.',
        valueHelp: 'file',
      )
      ..addOption('png', hide: true)
      ..addMultiOption(
        'cone',
        help:
            'Draw the cone of a cell, a cell pin (<cell>.<pin>), a net or a '
            "module port, as the app's cone view does. Repeatable.",
        valueHelp: 'name',
        splitCommas: false,
      )
      ..addMultiOption(
        'net',
        help: 'Draw a net with its driver and its loads. Repeatable.',
        valueHelp: 'name',
        splitCommas: false,
      )
      ..addMultiOption(
        'instance',
        help:
            'Draw an instance with the cells one step before and after it. '
            'Repeatable.',
        valueHelp: 'path',
        splitCommas: false,
      )
      ..addOption(
        'direction',
        help:
            'Which way a cone walks: fanin (its drivers, the default), '
            'fanout (its loads) or both.',
        valueHelp: 'way',
      )
      ..addOption(
        'depth',
        help:
            'How many levels a cone walks, from 1 to $kRenderDepthMax '
            '(default $kDefaultConeViewDepth).',
        valueHelp: 'n',
      )
      ..addOption(
        'scope',
        help:
            'The instance path of the scope to draw whole when no cone, net '
            'or instance is given (default: the top). A target name that '
            'does not start at the top is read from here.',
        valueHelp: 'path',
      )
      ..addMultiOption(
        'liberty',
        help:
            'A Liberty cell library: its cells are drawn as the app draws '
            'them, and HDL sources are elaborated with its cells as black '
            'boxes. Repeatable.',
        valueHelp: 'file',
        splitCommas: false,
      )
      ..addOption(
        'fanout-limit',
        help:
            'A net with more sinks than this draws its first sinks in name '
            'order and the rest as summary boxes, as the app does (default '
            '$kDefaultFanoutSummaryLimit; 0 leaves such a net unrouted).',
        valueHelp: 'n',
      )
      ..addOption(
        'fanout-group',
        help:
            "How a net's summary boxes are grouped: cell-type (the default), "
            'module or pin-role.',
        valueHelp: 'key',
      )
      ..addOption(
        'theme',
        help: "The app theme's colours: dark (the default) or light.",
        valueHelp: 'theme',
      )
      ..addMultiOption(
        'overlay',
        help:
            'An overlay file (JSON): cells, pins and nets to colour, label '
            'and flag, as File > Load Overlay draws them. An item the design '
            'does not have is a warning. Repeatable.',
        valueHelp: 'file',
        splitCommas: false,
      )
      ..addOption(
        'title',
        help: 'A title above the drawing.',
        valueHelp: 'text',
      )
      ..addOption(
        'caption',
        help: 'A caption below the drawing.',
        valueHelp: 'text',
      )
      ..addFlag(
        'legend',
        negatable: false,
        help: 'A legend: the marks, and what each frame shows.',
      );
  }

  @override
  Future<McpDocument> run(NetCommandContext context, ArgResults args) async {
    if (args.option('png') != null) {
      throw const NetUsageException(
        '`--png`: the command line writes SVG only, since a picture drawn '
        'without the app would differ from the one the app draws; convert '
        'the SVG (rsvg-convert, Inkscape) or use Export as PNG in the app',
      );
    }
    final svgArg = args.option('svg');
    if (svgArg == null || svgArg.isEmpty) {
      throw const NetUsageException('give the SVG file to write with --svg');
    }
    if (p.extension(svgArg).toLowerCase() != '.svg') {
      throw NetUsageException('`--svg $svgArg` is not a .svg file');
    }
    final svg = p.absolute(svgArg);
    final direction = args.option('direction') ?? 'fanin';
    if (!kRenderDirections.contains(direction)) {
      throw NetUsageException(
        '`--direction $direction` is not fanin, fanout or both',
      );
    }
    final depthArg = args.option('depth');
    final depth = depthArg == null
        ? kDefaultConeViewDepth
        : int.tryParse(depthArg);
    if (depth == null || depth < 1 || depth > kRenderDepthMax) {
      throw NetUsageException(
        '`--depth $depthArg` is a whole number from 1 to $kRenderDepthMax',
      );
    }
    final theme = args.option('theme') ?? 'dark';
    if (!kRenderThemes.contains(theme)) {
      throw NetUsageException('`--theme $theme` is not dark or light');
    }
    final limitArg = args.option('fanout-limit');
    final limit = limitArg == null
        ? kDefaultFanoutSummaryLimit
        : int.tryParse(limitArg);
    if (limit == null || limit < 0) {
      throw NetUsageException(
        '`--fanout-limit $limitArg` is a whole number, 0 or more',
      );
    }
    final groupArg = args.option('fanout-group') ?? 'cell-type';
    final groupBy = kRenderFanoutGroups[groupArg];
    if (groupBy == null) {
      throw NetUsageException(
        '`--fanout-group $groupArg` is not cell-type, module or pin-role',
      );
    }
    final fanout = FanoutSummaryOptions(limit: limit, groupBy: groupBy);
    final targets = <(RenderTargetKind, String)>[
      for (final c in args.multiOption('cone')) (RenderTargetKind.cone, c),
      for (final n in args.multiOption('net')) (RenderTargetKind.net, n),
      for (final i in args.multiOption('instance'))
        (RenderTargetKind.instance, i),
    ];
    for (final (kind, target) in targets) {
      if (target.trim().isEmpty) {
        throw NetUsageException('`--${kind.name}` needs a name');
      }
    }
    // Overlays are read before the design: a file that is not an overlay is
    // refused naming its line, and Yosys never runs for it.
    final overlays = <NetOverlaySource>[];
    for (final arg in args.multiOption('overlay')) {
      if (arg.trim().isEmpty) {
        throw const NetUsageException('`--overlay` needs a file');
      }
      final path = p.absolute(arg);
      try {
        overlays.add(await readNetOverlayFile(path));
      } on NetOverlayLoadException catch (e) {
        final line = e.line;
        return McpDocument(
          tool: context.program,
          command: name,
          outcome: McpOutcome.inputError,
          diagnostics: <McpDiagnostic>[
            McpDiagnostic.error(
              line == null ? 'overlay.unreadable' : 'overlay.malformed',
              '`$arg`: ${e.message}',
              fix: line == null
                  ? 'give the path of an overlay file'
                  : 'correct the file at line $line; the format is '
                        'docs.netcrux.app/reference/overlay-format/',
            ),
          ],
        );
      }
    }

    final (prepared, failed) = await prepareNetDesign(
      context,
      name,
      files: netDesignArguments(args),
      top: _top(args),
      liberty: <String>[
        for (final l in args.multiOption('liberty')) p.absolute(l),
      ],
    );
    if (failed != null) return failed;
    final design = prepared!.design;
    final model = design.model;
    final overlay = overlays.isEmpty
        ? NetOverlayResolution.empty
        : resolveNetOverlays(model, overlays);
    final warnings = <McpDiagnostic>[
      // A drawing carries no locations, so nothing about links applies.
      for (final w in design.warnings)
        if (w.code != 'link.unavailable') w,
      // Every overlay item that marks nothing, with its reason.
      for (final miss in overlay.unresolved)
        McpDiagnostic.warning(
          'overlay.unresolved',
          miss.text,
        ),
    ];
    McpDocument refuse(
      McpOutcome outcome,
      String code,
      String message, {
      String? fix,
      List<McpEngine> engines = const <McpEngine>[],
    }) => McpDocument(
      tool: context.program,
      command: name,
      outcome: outcome,
      engines: <McpEngine>[...design.engines, ...engines],
      design: design.fingerprint,
      diagnostics: <McpDiagnostic>[
        ...warnings,
        McpDiagnostic.error(code, message, fix: fix),
      ],
    );

    final HierarchyNode base;
    final scopeArg = args.option('scope');
    try {
      base = scopeAtPath(model, scopeArg ?? '');
    } on ScopeRenderException catch (e) {
      return refuse(
        McpOutcome.inputError,
        'scope.not_found',
        '`--scope $scopeArg`: ${e.message}',
        fix: 'find the instance paths with `netcrux info <design>`',
      );
    }

    // Each target resolved to its scope and the part of it to draw; scopes
    // in the order their first target names them.
    final graphs = <HierarchyNode, SchematicGraph>{};
    SchematicGraph graphOf(HierarchyNode node) => graphs[node] ??=
        SchematicGraphBuilder(liberty: prepared.symbols).build(model, node);
    final parts = <HierarchyNode, _Part>{};
    for (final (kind, target) in targets) {
      final resolved = _resolve(
        model,
        base,
        kind,
        target,
        graphOf,
        direction: direction,
        depth: depth,
      );
      switch (resolved) {
        case _Refusal(:final code, :final message, :final fix):
          return refuse(McpOutcome.inputError, code, message, fix: fix);
        case _Resolved(:final scope, :final members, :final label):
          (parts[scope] ??= _Part(scope))
            ..add(members, label, cone: kind == RenderTargetKind.cone)
            ..targets.add(<String, Object?>{'kind': kind.name, 'name': target});
      }
    }

    if (parts.isEmpty) {
      parts[base] = _Part(base)
        ..whole = true
        ..targets.add(<String, Object?>{
          'kind': RenderTargetKind.scope.name,
          'name': base.canonicalPath(model),
        })
        ..labels.add('scope ${base.canonicalPath(model)}, whole');
    }
    for (final part in parts.values) {
      final graph = graphOf(part.scope);
      final cells = part.whole ? graph.cells.length : part.cells.length;
      if (cells > kDefaultLayoutCellLimit) {
        return refuse(
          McpOutcome.inputError,
          'render.too_large',
          '`${part.scope.canonicalPath(model)}` would draw $cells cells, more '
              'than the $kDefaultLayoutCellLimit the app lays out without '
              'asking',
          fix: 'draw a cone, net or instance of it',
        );
      }
    }

    final ElkSolver solver;
    try {
      solver = _solver();
    } on LayoutException catch (e) {
      final file = e.engineFile ?? 'elk_ffi';
      return refuse(
        McpOutcome.engineError,
        'engine.missing',
        e.message,
        fix:
            'reinstall the netcrux command line, whose lib/ directory beside '
            'bin/ holds $file',
      );
    }
    final engine = McpEngine(
      name: 'elk_ffi',
      version: _engineVersion(solver.engineDescription),
    );
    final frames = <SvgExportFrame>[];
    final described = <Object?>[];
    // Several cones in one scope are several traces, as on the canvas: each
    // drawn in the next colour of the trace palette, its legend line given a
    // swatch of it. One cone in a scope is drawn plain, as the app draws one
    // trace.
    final legendColors = <String?>[];
    var traceSlot = 0;
    try {
      for (final part in parts.values) {
        final traces = <SvgExportTrace>[];
        final severalCones = part.coneCount > 1;
        for (var i = 0; i < part.labels.length; i++) {
          final cone = i < part.cones.length ? part.cones[i] : null;
          if (severalCones && cone != null) {
            final color = traceCssColor(traceSlot++, dark: theme == 'dark');
            traces.add(
              SvgExportTrace(
                color: color,
                cellIds: cone.highlightedCellIds,
                edgeIds: cone.highlightedEdgeIds,
              ),
            );
            legendColors.add(color);
          } else {
            legendColors.add(null);
          }
        }
        final graph = graphOf(part.scope);
        final laidOut = part.whole
            ? layOutScope(
                model,
                part.scope,
                solver.solve,
                liberty: prepared.symbols,
                fanout: fanout,
              )
            : layOutScopePart(
                model,
                part.scope,
                graph,
                part.overlay(),
                solver.solve,
                liberty: prepared.symbols,
                fanout: fanout,
              );
        final scopePath = part.scope.canonicalPath(model);
        final module = part.scope.moduleName;
        final names = svgExportNamesFor(model, part.scope);
        frames.add(
          SvgExportFrame(
            graph: laidOut,
            names: names,
            heading: '$scopePath ($module)',
            traces: traces,
            overlay: overlay.marksOf(part.scope),
          ),
        );
        described.add(<String, Object?>{
          'scope': scopePath,
          'module': module,
          'targets': part.targets,
          'cells': laidOut.graph.cells.length,
          'ports': laidOut.graph.boundaryPorts.length,
          // Nets, not bits: a bus's wires are one net, as the SVG groups
          // them.
          'nets': <String>{
            for (final e in laidOut.graph.edges) names.netPath(e.netId),
          }.length,
        });
      }
    } on LayoutException catch (e) {
      return refuse(
        McpOutcome.engineError,
        'layout.failed',
        'the layout engine could not lay the drawing out: ${e.message}',
        engines: <McpEngine>[engine],
      );
    } finally {
      solver.dispose();
    }

    final palette = theme == 'light'
        ? SvgExportPalette.netcruxLight
        : SvgExportPalette.netcruxDark;
    final title = args.option('title');
    final caption = args.option('caption');
    final legend = args.flag('legend');
    const exporter = SvgExporter();
    final text =
        frames.length == 1 && title == null && caption == null && !legend
        // One frame and nothing around it: the app's own export, byte for
        // byte, as Export as SVG writes this scope or cone view.
        ? exporter.toSvg(
            frames.single.graph,
            palette: palette,
            names: frames.single.names,
            traces: frames.single.traces,
            overlay: frames.single.overlay,
          )
        : exporter.toDocument(
            frames,
            title: title,
            caption: caption,
            legend: legend
                ? <String>[for (final part in parts.values) ...part.labels]
                : null,
            legendColors: legendColors,
            palette: palette,
          );
    try {
      await File(svg).parent.create(recursive: true);
      await File(svg).writeAsString(text);
    } on FileSystemException catch (e) {
      return refuse(
        McpOutcome.inputError,
        'render.unwritable',
        '`$svg` could not be written: ${e.message}',
        engines: <McpEngine>[engine],
      );
    }
    return McpDocument(
      tool: context.program,
      command: name,
      outcome: McpOutcome.completed,
      engines: <McpEngine>[...design.engines, engine],
      design: design.fingerprint,
      body: <String, Object?>{
        'files': <Object?>[
          <String, Object?>{
            'path': svg,
            'format': 'svg',
            'bytes': File(svg).lengthSync(),
          },
        ],
        'frames': described,
      },
      diagnostics: warnings,
    );
  }

  @override
  List<String> describe(Map<String, Object?> body) => <String>[
    for (final f
        in (body['files']! as List<Object?>).cast<Map<String, Object?>>())
      'wrote ${f['path']}',
    for (final f
        in (body['frames']! as List<Object?>).cast<Map<String, Object?>>())
      _describeFrame(f),
  ];

  static String _describeFrame(Map<String, Object?> f) =>
      '  ${f['scope']} (${f['module']}): ${f['cells']} cells, '
      '${f['ports']} ports, ${f['nets']} nets';

  static String? _top(ArgResults args) {
    final top = args.option('top');
    if (top == null) return null;
    if (top.isEmpty || top.startsWith('-')) {
      throw NetUsageException('`--top $top` is not a module name');
    }
    return top;
  }

  /// `elkrs 0.1.1` from the engine's `native (elkrs 0.1.1)`.
  static String _engineVersion(String description) {
    final match = RegExp(r'\((.*)\)').firstMatch(description);
    return (match?.group(1) ?? description).trim();
  }
}

/// The part of one scope a render draws: the members of every target in it,
/// together, and a line for each target.
class _Part {
  _Part(this.scope);

  final HierarchyNode scope;
  final Set<String> cells = <String>{};
  final Set<String> ports = <String>{};
  final Set<String> edges = <String>{};
  final List<String> labels = <String>[];
  final List<Object?> targets = <Object?>[];

  /// Each target's members when it is a cone, `null` for a net or an
  /// instance, by the index of its line in [labels].
  final List<TraceOverlay?> cones = <TraceOverlay?>[];
  bool whole = false;

  /// How many of the part's targets are cones.
  int get coneCount => cones.whereType<TraceOverlay>().length;

  void add(TraceOverlay members, String label, {required bool cone}) {
    cells.addAll(members.highlightedCellIds);
    ports.addAll(members.highlightedBoundaryPortIds);
    edges.addAll(members.highlightedEdgeIds);
    labels.add(label);
    cones.add(cone ? members : null);
  }

  TraceOverlay overlay() => TraceOverlay(
    mode: TraceOverlayMode.fanin,
    highlightedCellIds: cells,
    highlightedEdgeIds: edges,
    highlightedBoundaryPortIds: ports,
  );
}

sealed class _Resolution {
  const _Resolution();
}

final class _Resolved extends _Resolution {
  const _Resolved(this.scope, this.members, this.label);
  final HierarchyNode scope;
  final TraceOverlay members;
  final String label;
}

final class _Refusal extends _Resolution {
  const _Refusal(this.code, this.message, {this.fix});
  final String code;
  final String message;
  final String? fix;
}

/// [target] of [kind] in [model]: its scope and the part of that scope's
/// schematic it draws, or why there is none. A name is read as every
/// command reads one ([findNetElement]), then, when it does not start at
/// the top, from [base].
_Resolution _resolve(
  NetlistModel model,
  HierarchyNode base,
  RenderTargetKind kind,
  String target,
  SchematicGraph Function(HierarchyNode node) graphOf, {
  required String direction,
  required int depth,
}) {
  final basePath = base.canonicalPath(model);
  NetElementFound? find(String name) {
    final found = findNetElement(model, name);
    if (found != null || base.depth == 0) return found;
    return findNetElement(model, '$basePath.$name');
  }

  const fix = 'find its full name with `netcrux search <design> <name>`';
  final found = find(target);
  switch (kind) {
    case RenderTargetKind.instance:
      if (found == null || !found.isCell) {
        return _Refusal(
          'name.not_found',
          'the design has no instance `$target`',
          fix: fix,
        );
      }
      final graph = graphOf(found.scope);
      if (!graph.cells.any((c) => c.id == found.leaf)) {
        return _notDrawn(model, found.scope, target);
      }
      return _Resolved(
        found.scope,
        coneViewMembership(
          graph,
          SelectedElementCell(cellId: found.leaf),
          direction: ConeViewDirection.fanInAndFanOut,
          depth: 1,
        ),
        'instance ${found.scope.canonicalPath(model)}.${found.leaf}',
      );
    case RenderTargetKind.net:
      if (found == null || (found.isCell && !found.ambiguous)) {
        return _Refusal(
          'name.not_found',
          'the design has no net `$target`',
          fix: fix,
        );
      }
      final graph = graphOf(found.scope);
      final roots = _netRoots(model, found, graph);
      if (roots.isEmpty) return _notDrawn(model, found.scope, target);
      final cells = <String>{};
      final ports = <String>{};
      final edges = <String>{};
      for (final root in roots) {
        addConeAnchors(graph, root, cells, ports, edges);
      }
      if (cells.isEmpty && ports.isEmpty) {
        return _notDrawn(model, found.scope, target);
      }
      return _Resolved(
        found.scope,
        TraceOverlay(
          mode: TraceOverlayMode.fanin,
          highlightedCellIds: cells,
          highlightedEdgeIds: edges,
          highlightedBoundaryPortIds: ports,
        ),
        'net ${found.scope.canonicalPath(model)}.${found.leaf}',
      );
    case RenderTargetKind.cone:
      final (scope, roots) = switch (found) {
        null => _pinRoot(model, target, find),
        _ when found.isCell => (
          found.scope,
          <SelectedElement>[SelectedElementCell(cellId: found.leaf)],
        ),
        _ => (found.scope, _netRoots(model, found, graphOf(found.scope))),
      };
      if (scope == null) {
        return _Refusal(
          'name.not_found',
          'the design has no cell, pin, net or port `$target`',
          fix: fix,
        );
      }
      final graph = graphOf(scope);
      if (roots.isEmpty) return _notDrawn(model, scope, target);
      var members = _cone(graph, roots.first, direction, depth);
      for (final root in roots.skip(1)) {
        members = unionConeMembership(
          members,
          _cone(graph, root, direction, depth),
        );
      }
      if (members.highlightedCellIds.isEmpty &&
          members.highlightedBoundaryPortIds.isEmpty) {
        return _notDrawn(model, scope, target);
      }
      final way = switch (direction) {
        'fanout' => 'fan-out',
        'both' => 'fan-in and fan-out',
        _ => 'fan-in',
      };
      return _Resolved(
        scope,
        members,
        'cone of $target, $way, $depth ${depth == 1 ? 'level' : 'levels'}',
      );
    case RenderTargetKind.scope:
      throw StateError('a scope is not a named target');
  }
}

_Refusal _notDrawn(NetlistModel model, HierarchyNode scope, String target) =>
    _Refusal(
      'render.not_drawn',
      '`$target` has nothing drawn on the schematic of '
          '`${scope.canonicalPath(model)}`',
      fix: 'draw the whole scope with --scope',
    );

/// The cone of [root] in [graph], walked [direction] for [depth] levels as
/// the app's cone view walks it; `fanout` walks the loads alone.
TraceOverlay _cone(
  SchematicGraph graph,
  SelectedElement root,
  String direction,
  int depth,
) => switch (direction) {
  'fanout' => coneMembership(
    graph,
    root,
    mode: ConeOfInfluenceMode.fanout,
    depth: depth,
  ),
  'both' => coneViewMembership(
    graph,
    root,
    direction: ConeViewDirection.fanInAndFanOut,
    depth: depth,
  ),
  _ => coneViewMembership(
    graph,
    root,
    direction: ConeViewDirection.fanIn,
    depth: depth,
  ),
};

/// Where the net [found] is on its scope's [graph]: the module port of that
/// name, when there is one, and every wire carrying one of its bits.
List<SelectedElement> _netRoots(
  NetlistModel model,
  NetElementFound found,
  SchematicGraph graph,
) {
  final module = found.scope.resolve(model);
  if (module == null) return const <SelectedElement>[];
  final net = findNetNamed(module, found.leaf);
  if (net == null) return const <SelectedElement>[];
  final bits = <int>{
    for (final b in net.bits)
      if (b is NetBit) b.netId,
  };
  final port = 'port:${net.name}';
  return <SelectedElement>[
    if (graph.boundaryPorts.any((b) => b.id == port))
      SelectedElementBoundaryPort(portId: port, portName: net.name),
    for (final edge in graph.edges)
      if (bits.contains(edge.netId))
        SelectedElementWire(edgeId: edge.id, netId: edge.netId),
  ];
}

/// A cell pin `<cell>.<pin>`: the pin's scope and the pin as a root, or no
/// scope when [target] names none.
(HierarchyNode?, List<SelectedElement>) _pinRoot(
  NetlistModel model,
  String target,
  NetElementFound? Function(String name) find,
) {
  final dot = target.lastIndexOf('.');
  if (dot <= 0 || dot == target.length - 1) return (null, const []);
  final cell = find(target.substring(0, dot));
  if (cell == null || !cell.isCell) return (null, const []);
  final module = cell.scope.resolve(model);
  final pin = target.substring(dot + 1);
  if (module?.cells[cell.leaf]?.connections.containsKey(pin) != true) {
    return (null, const []);
  }
  return (
    cell.scope,
    <SelectedElement>[
      SelectedElementPort(
        cellId: cell.leaf,
        portId: '${cell.leaf}:$pin',
        portName: pin,
      ),
    ],
  );
}
