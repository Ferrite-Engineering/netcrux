// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// `netcrux render` of a whole scope writes the file the app's Export as SVG
// writes for that scope: the app's own path (the laid-out graph provider,
// the native layout engine, `SchematicExportController.exportSvg` under the
// app's theme) is the oracle, and the command's file must equal it byte for
// byte. The colours the command takes without a Flutter theme are held to
// the theme here too.

import 'dart:io';

import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/core/theme/netcrux_theme.dart';
import 'package:netcrux/domain/models/netlist/netlist_model.dart';
import 'package:netcrux/features/hierarchy/providers/hierarchy_tree_notifier.dart';
import 'package:netcrux/features/project/providers/current_laid_out_graph_provider.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/features/viewer/services/schematic_export_controller.dart';
import 'package:netcrux/features/viewer/services/svg_export_palette_from_theme.dart';
import 'package:netcrux/headless/netcrux_cli.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/export/svg_exporter.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/layout/elk_layout_service_provider.dart';
import 'package:netcrux/services/layout/native_elk_solver.dart';
import 'package:netcrux/services/yosys/isolate_netlist_parser.dart';
import 'package:path/path.dart' as p;

import '../helpers/elk_ffi_library_gate.dart';
import '../helpers/telemetry_test_overrides.dart';

NetlistModel? _model;

class _Loaded extends LoadedNetlist {
  @override
  Future<NetlistModel?> build() async => _model;
}

void main() {
  test("the command's colours are the app themes'", () {
    for (final (theme, palette) in <(ThemeData, SvgExportPalette)>[
      (NetcruxTheme.dark(), SvgExportPalette.netcruxDark),
      (NetcruxTheme.light(), SvgExportPalette.netcruxLight),
    ]) {
      final app = svgExportPaletteFromTheme(theme);
      expect(
        <String>[
          palette.background,
          palette.body,
          palette.stroke,
          palette.label,
          palette.wire,
          palette.port,
          palette.pin,
          palette.undriven,
        ],
        <String>[
          app.background,
          app.body,
          app.stroke,
          app.label,
          app.wire,
          app.port,
          app.pin,
          app.undriven,
        ],
      );
    }
  });

  for (final theme in <String>['dark', 'light']) {
    testWidgets('render of counter.json is Export as SVG of its top scope, '
        '$theme theme', (tester) async {
      if (!requireElkFfiLibrary()) return;
      final counter = p.absolute('spec', 'fixtures', 'counter.json');
      final dir = Directory.systemTemp.createTempSync('netcrux_render_app_');
      addTearDown(() => dir.deleteSync(recursive: true));

      _model = (await tester.runAsync(
        () => parseNetlistFileWithBlackBoxesOnIsolate(counter),
      ))!.model;
      final container = ProviderContainer(
        overrides: [
          ...netcruxTelemetryTestOverrides(),
          loadedNetlistProvider.overrideWith(_Loaded.new),
          elkLayoutServiceProvider.overrideWith((ref) {
            final service = ElkLayoutService(
              solverFactory: NativeElkSolver.open,
            );
            ref.onDispose(service.dispose);
            return service;
          }),
        ],
      );
      addTearDown(container.dispose);
      await tester.runAsync(() => container.read(loadedNetlistProvider.future));
      container.read(hierarchyTreeProvider.notifier).setModel(_model);
      await tester.runAsync(
        () => container.read(currentLaidOutGraphProvider.future),
      );

      late SchematicExportController controller;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: theme == 'dark' ? NetcruxTheme.dark() : NetcruxTheme.light(),
            localizationsDelegates: L10N.localizationsDelegates,
            supportedLocales: L10N.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  controller = SchematicExportController(
                    container: container,
                    context: context,
                    l10n: L10N.of(context),
                    canvasKey: null,
                    pickSavePath: (name) async => p.join(dir.path, name),
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(controller.exportSvg);
      await tester.pump();
      final app = File(p.join(dir.path, 'schematic.svg')).readAsStringSync();

      final rendered = p.join(dir.path, 'render.svg');
      final code = await tester.runAsync(
        () => NetCruxCli(telemetry: () => null).run(
          <String>['render', counter, '--svg', rendered, '--theme', theme],
          out: StringBuffer(),
          err: StringBuffer(),
        ),
      );
      expect(code, 0);
      expect(File(rendered).readAsStringSync(), app);
      expect(app, contains('data-path="top.q_reg"'));
    });
  }
}
