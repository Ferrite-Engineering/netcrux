// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/viewer/providers/cone_view_notifier.dart';
import 'package:netcrux/services/overlay/net_overlay_cone_marks.dart';
import 'package:netcrux/services/overlay/net_overlay_file.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// Reads an overlay file. [readNetOverlayFile] unless a test gives another.
typedef NetOverlayReader = Future<NetOverlaySource> Function(String path);

/// One overlay file of a tab: its contents, or, for a file restored from a
/// session or the workspace that cannot be read any more, why not.
@immutable
class LoadedNetOverlay {
  /// A file.
  const LoadedNetOverlay({required this.path, this.source, this.error});

  /// The file's path.
  final String path;

  /// Its contents, when it was read.
  final NetOverlaySource? source;

  /// Why it could not be read, when it was not.
  final NetOverlayLoadException? error;
}

/// The overlay files of a tab, in the order they were loaded.
///
/// Independent of the tab's design: a reload of the design (its sources
/// changed) keeps them, and [netOverlayResolutionProvider] places them again
/// in the new netlist. Per tab ([netcruxTabOverridesFactory]).
class NetOverlayFilesNotifier extends Notifier<List<LoadedNetOverlay>> {
  @override
  List<LoadedNetOverlay> build() => const <LoadedNetOverlay>[];

  /// The reader [load] and [restore] use; a test replaces it.
  @visibleForTesting
  NetOverlayReader reader = readNetOverlayFile;

  /// The paths of the loaded files, in order, for the session and the tab
  /// payload.
  List<String> get paths => <String>[for (final f in state) f.path];

  /// Reads [path] and adds it, or reads it again in place when it is loaded
  /// already. Throws [NetOverlayLoadException] (naming the line for a file
  /// that is not an overlay) and leaves the list as it was.
  Future<NetOverlaySource> load(String path) async {
    final source = await reader(path);
    final loaded = LoadedNetOverlay(path: path, source: source);
    final at = state.indexWhere((f) => f.path == path);
    state = <LoadedNetOverlay>[
      for (final (i, f) in state.indexed)
        if (i == at) loaded else f,
      if (at < 0) loaded,
    ];
    return source;
  }

  /// Bumped by every [restore] and [clear]: a restore still reading when a
  /// newer restore or a clear arrives drops its result.
  int _restoreGeneration = 0;

  /// Replaces the list with [paths], each read now. A file that cannot be
  /// read is kept with its error, so Diagnostics says so and the next save
  /// still names it.
  ///
  /// The reads take time, and callers may not await this (a tab restored at
  /// launch). So the result is dropped when the tab closed meanwhile, or a
  /// newer [restore] or a [clear] came in, and a file [load]ed while it read
  /// is kept after the restored ones rather than overwritten.
  Future<void> restore(List<String> paths) async {
    final generation = ++_restoreGeneration;
    final before = state;
    final files = <LoadedNetOverlay>[];
    for (final path in paths) {
      try {
        files.add(LoadedNetOverlay(path: path, source: await reader(path)));
      } on NetOverlayLoadException catch (e) {
        files.add(LoadedNetOverlay(path: path, error: e));
      }
    }
    if (!ref.mounted || generation != _restoreGeneration) return;
    final restored = <String>{for (final f in files) f.path};
    state = List<LoadedNetOverlay>.unmodifiable(<LoadedNetOverlay>[
      ...files,
      // Loaded while the restore read, so not among what it replaces.
      for (final f in state)
        if (!before.contains(f) && !restored.contains(f.path)) f,
    ]);
  }

  /// Removes every overlay file.
  void clear() {
    _restoreGeneration++;
    if (state.isEmpty) return;
    state = const <LoadedNetOverlay>[];
  }
}

/// The overlay files of the tab. See [NetOverlayFilesNotifier].
final netOverlayFilesProvider =
    NotifierProvider<NetOverlayFilesNotifier, List<LoadedNetOverlay>>(
      NetOverlayFilesNotifier.new,
      name: 'netOverlayFilesProvider',
    );

/// The tab's overlay files placed in the tab's design: the marks of each
/// scope and the items that resolve nowhere. Empty while there is no design
/// or no file. See [netOverlayResolution].
final netOverlayResolutionProvider = Provider<NetOverlayResolution>(
  netOverlayResolution,
  name: 'netOverlayResolutionProvider',
);

/// Body of [netOverlayResolutionProvider], shared with the tab override.
NetOverlayResolution netOverlayResolution(Ref ref) {
  final files = ref.watch(netOverlayFilesProvider);
  final model = ref.watch(loadedNetlistProvider).value;
  if (files.isEmpty || model == null) return NetOverlayResolution.empty;
  return resolveNetOverlays(model, <NetOverlaySource>[
    for (final f in files) ?f.source,
  ]);
}

/// The overlay marks on the scope the tab's canvas shows, or null when it
/// has none (the painter then skips its overlay pass).
///
/// When the canvas shows a cone view that crossed module boundaries, the
/// marks of every scope it is drawn over, by the drawn ids
/// ([crossingConeOverlayMarks]), so a mark inside a frame is drawn there.
final netOverlayScopeMarksProvider = Provider<NetOverlayScopeMarks?>(
  netOverlayScopeMarks,
  name: 'netOverlayScopeMarksProvider',
);

/// Body of [netOverlayScopeMarksProvider], shared with the tab override.
NetOverlayScopeMarks? netOverlayScopeMarks(Ref ref) {
  final resolution = ref.watch(netOverlayResolutionProvider);
  if (resolution.scopes.isEmpty) return null;
  final scope = ref.watch(hierarchyTreeProvider).selected;
  // Only a cone view that may cross reads the laid-out graph, which the
  // canvas holds then anyway; the whole scope never waits on a layout here.
  final cone = ref.watch(coneViewProvider);
  if (scope != null &&
      cone != null &&
      cone.scope == scope &&
      !cone.stayInScope) {
    final laidOut = ref.watch(currentLaidOutGraphProvider).value;
    final extent = laidOut?.cone;
    if (laidOut != null && extent != null && extent.crossesScopes) {
      final marks = crossingConeOverlayMarks(
        resolution,
        scope: scope,
        cone: extent,
        graph: laidOut.graph,
      );
      return marks.isEmpty ? null : marks;
    }
  }
  final marks = resolution.marksOf(scope);
  return marks.isEmpty ? null : marks;
}

/// The tab's Diagnostics lines for its overlays, in the drawer's
/// `<file>:<line>: Warning: <message>` form: one per item that resolves
/// nowhere, with its reason, and one per restored file that cannot be read.
final netOverlayDiagnosticLinesProvider = Provider<List<String>>(
  netOverlayDiagnosticLines,
  name: 'netOverlayDiagnosticLinesProvider',
);

/// Body of [netOverlayDiagnosticLinesProvider], shared with the tab override.
List<String> netOverlayDiagnosticLines(Ref ref) {
  final files = ref.watch(netOverlayFilesProvider);
  if (files.isEmpty) return const <String>[];
  final resolution = ref.watch(netOverlayResolutionProvider);
  return <String>[
    for (final f in files)
      if (f.error case final error?)
        '${f.path}:${error.line ?? 1}: Warning: ${_notLoaded(error)}',
    for (final miss in resolution.unresolved)
      '${miss.file}:${miss.item.line}: Warning: ${miss.text}',
  ];
}

String _notLoaded(NetOverlayLoadException error) =>
    'overlay not loaded: ${error.message}';
