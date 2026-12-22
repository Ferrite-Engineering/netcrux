// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'bottom_dock_maximized_provider.g.dart';

/// Whether the bottom dock is maximized: it takes the window's height down to
/// the center region's floor, and its stored height is only where restoring
/// returns to.
///
/// The dock's maximize button toggles it; a drag on the dock's divider, or
/// collapsing the dock, clears it, since either is the user choosing a real
/// size again. Root-scoped like `panelLayoutProvider`, and deliberately not
/// persisted: a relaunch opens at the stored height.
@Riverpod(keepAlive: true)
class BottomDockMaximized extends _$BottomDockMaximized {
  @override
  bool build() => false;

  /// Maximizes the dock, or restores it.
  void toggle() => state = !state;

  /// Restores the dock to its stored height.
  void clear() => state = false;
}
