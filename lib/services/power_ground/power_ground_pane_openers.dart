// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Opens, focuses or closes the Power and Ground pane.
///
/// The default is a no-op so `NetcruxAction.showPowerGroundAnalysisPane`
/// stays discoverable in the menu bar and the palette of an open-core build;
/// the Pro overlay overrides it with a callback that toggles the pane in the
/// analysis dock.
typedef ShowPowerGroundAnalysisPaneOpener = void Function(BuildContext context);

/// Runs the power and ground check, installs the result in the tab's pane
/// state and opens the pane. The default is a no-op.
typedef RunPowerGroundAnalysisOpener =
    void Function(BuildContext context, WidgetRef ref);

/// Open-core extension point for showing the Power and Ground pane.
final showPowerGroundAnalysisPaneOpenerProvider =
    Provider<ShowPowerGroundAnalysisPaneOpener>(
      (_) => (_) {
        // Open-core no-op; the Pro overlay mounts the pane.
      },
      name: 'showPowerGroundAnalysisPaneOpenerProvider',
    );

/// Open-core extension point for running the power and ground check.
final runPowerGroundAnalysisOpenerProvider =
    Provider<RunPowerGroundAnalysisOpener>(
      (_) => (_, _) {
        // Open-core no-op; the Pro overlay runs the check.
      },
      name: 'runPowerGroundAnalysisOpenerProvider',
    );
