// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/features/overlay/providers/net_overlay_providers.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/services/overlay/net_overlay_file.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// What loading one overlay file into a tab did: the reason it was refused
/// (and the line of the problem when the file was read), or, when it loaded,
/// how many of its items the tab's design places (`null` while the tab has
/// no design yet).
///
/// [refused] is for the person at this NetCrux (a toast, Diagnostics): it
/// may quote a value from the file. A peer is answered with fixed text.
typedef NetOverlayLoadOutcome = ({
  String? refused,
  int? refusedLine,
  int? placed,
  int total,
});

/// Loads the overlay file at [path] into the tab behind [tab], the one path
/// File > Load Overlay… and a CXP `overlay` artifact share, then hands the
/// tab's overlay paths to [persist] (the tab payload, so a restart restores
/// them).
///
/// A file that cannot be read or is not an overlay changes nothing and is
/// answered with its reason, which names the line and never the path.
Future<NetOverlayLoadOutcome> loadNetOverlayIntoTab(
  ProviderContainer tab,
  String path, {
  Future<void> Function(List<String> paths)? persist,
}) async {
  final files = tab.read(netOverlayFilesProvider.notifier);
  final NetOverlaySource source;
  try {
    source = await files.load(path);
  } on NetOverlayLoadException catch (e) {
    return (refused: e.message, refusedLine: e.line, placed: null, total: 0);
  }
  await persist?.call(files.paths);
  final model = tab.read(loadedNetlistProvider).value;
  final total = source.document.items.length;
  if (model == null) {
    return (refused: null, refusedLine: null, placed: null, total: total);
  }
  final placed = resolveNetOverlays(model, <NetOverlaySource>[
    source,
  ]).resolvedCount;
  return (refused: null, refusedLine: null, placed: placed, total: total);
}
