// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_settings/crux_settings.dart';
import 'package:netcrux/domain/enums/elaboration_time_limit.dart';
import 'package:netcrux/domain/enums/yosys_path_mode.dart';
import 'package:netcrux/domain/models/app_settings.dart';
import 'package:netcrux/domain/models/layout/fanout_summary.dart';
import 'package:netcrux/domain/models/panel_layout_state.dart';
import 'package:netcrux/services/settings/netcrux_settings_codec.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'app_settings_provider.g.dart';

/// Provides the [SettingsService] that owns NetCrux's persistent settings.
///
/// Test code can override this provider with a service that points at a
/// stub `SharedPreferences` instance (`SharedPreferences.setMockInitialValues({})`
/// in setUp + `SettingsService(codec, prefsOverride: prefs)` here).
@Riverpod(keepAlive: true)
SettingsService<AppSettings> settingsService(Ref ref) {
  return const SettingsService<AppSettings>(NetcruxSettingsCodec());
}

/// Active [AppSettings]. Notifier loads from disk on first read and saves
/// after every mutation. Mutations go through dedicated methods so the
/// surface stays small as more settings land.
@Riverpod(keepAlive: true)
class AppSettingsNotifier extends _$AppSettingsNotifier {
  @override
  Future<AppSettings> build() async {
    final service = ref.watch(settingsServiceProvider);
    return await service.load();
  }

  /// Replaces the recent-projects list. The shared Recent list owns the
  /// ordering, the cap and the removal rules and calls this to save.
  Future<void> setRecentProjectPaths(List<String> paths) async {
    await _update(
      (current) => current.copyWith(
        recentProjectPaths: List<String>.unmodifiable(paths),
      ),
    );
  }

  /// Replaces the recent-source-files list (see [setRecentProjectPaths]).
  Future<void> setRecentSourceFilePaths(List<String> paths) async {
    await _update(
      (current) => current.copyWith(
        recentSourceFilePaths: List<String>.unmodifiable(paths),
      ),
    );
  }

  /// Replaces the recent-workspaces list (see [setRecentProjectPaths]).
  Future<void> setRecentWorkspacePaths(List<String> paths) async {
    await _update(
      (current) => current.copyWith(
        recentWorkspacePaths: List<String>.unmodifiable(paths),
      ),
    );
  }

  /// Updates the auto-reload mode.
  /// Persists the UI language ([CoreSettings.locale]); `app.dart` watches
  /// it and rebuilds `MaterialApp.locale`, so the switch applies live.
  Future<void> setLocale(String locale) async {
    await _update(
      (current) => current.copyWith(
        core: current.core.copyWith(locale: locale),
      ),
    );
  }

  Future<void> setAutoReloadMode(AutoReloadMode mode) async {
    await _update(
      (current) => current.copyWith(
        core: current.core.copyWith(autoReloadMode: mode),
      ),
    );
  }

  /// Sets the active color-theme preset id (e.g. `crux-dark`,
  /// `solarized-dark`). Wired through `cruxColorThemeProvider` by the
  /// NetCrux notifier override — the in-memory theme rebuilds from the
  /// persisted name + overrides on the next read.
  Future<void> setActiveThemeName(String name) async {
    await _update(
      (current) => current.copyWith(
        core: current.core.copyWith(activeThemeName: name),
      ),
    );
  }

  /// Replaces the flat token-path override map fed into the
  /// `cruxColorThemeProvider` bridge. Pass an empty map to clear all
  /// overrides.
  Future<void> setThemeOverrides(Map<String, String> overrides) async {
    await _update(
      (current) => current.copyWith(
        core: current.core.copyWith(
          themeOverrides: Map<String, String>.unmodifiable(overrides),
        ),
      ),
    );
  }

  /// Switches the Yosys path-resolution strategy
  /// ([YosysPathMode.autoDetect] / [YosysPathMode.custom]; the UI does not
  /// offer [YosysPathMode.bundled]). Settings → Engines → Yosys writes
  /// through this method; the elaboration backend listens via
  /// `effectiveYosysExecutableProvider`.
  Future<void> setYosysPathMode(YosysPathMode mode) async {
    await _update(
      (current) => current.copyWith(yosysPathMode: mode),
    );
  }

  /// Updates the user-supplied custom Yosys executable path. Used
  /// only when [YosysPathMode.custom] is active. Empty string clears
  /// the field; the Settings UI surfaces an empty-path validation
  /// error in that case.
  Future<void> setYosysCustomPath(String path) async {
    await _update(
      (current) => current.copyWith(yosysCustomPath: path),
    );
  }

  /// Updates the editor invocation command honoured by the CXP
  /// `request_open_source` handler. Tokens `{file}` and `{line}` are
  /// substituted at invocation time. Empty string disables shell-out.
  Future<void> setCxpEditorCommand(String command) async {
    await _update(
      (current) => current.copyWith(cxpEditorCommand: command),
    );
  }

  /// Sets the name new review notes and replies are signed with; empty
  /// leaves them unsigned.
  Future<void> setNoteAuthorName(String name) async {
    await _update((current) => current.copyWith(noteAuthorName: name.trim()));
  }

  /// Enables or disables the automatic update check (launch, periodic, and
  /// on-resume). `autoUpdateCheckEnabledProvider` reads the flag; the manual
  /// "Check for Updates" action ignores it and always runs.
  Future<void> setAutoCheckForUpdates({required bool enabled}) async {
    await _update(
      (current) => current.copyWith(autoCheckForUpdates: enabled),
    );
  }

  /// Enables or disables rehydrating the persisted workspace document at
  /// launch. Read by `NetcruxWorkspaceNotifier.shouldRestoreOnLaunch` before
  /// the document is loaded; turning it off leaves `workspace.json` on disk,
  /// so turning it back on restores the session that was there. Surfaced in
  /// Settings → General.
  Future<void> setRestoreTabsOnLaunch({required bool enabled}) async {
    await _update(
      (current) => current.copyWith(
        core: current.core.copyWith(restoreTabsOnLaunch: enabled),
      ),
    );
  }

  /// Enables or disables the diagnostics surfaces in release builds
  /// (Settings → Advanced). Debug and profile builds ignore the flag —
  /// see `diagnosticsEnabledProvider`.
  Future<void> setDiagnosticsEnabled({required bool enabled}) async {
    await _update(
      (current) => current.copyWith(
        core: current.core.copyWith(diagnosticsEnabled: enabled),
      ),
    );
  }

  /// Sets the largest scope, in cells, that is laid out without asking
  /// (see [AppSettings.layoutCellLimit]). `0` removes the limit; a negative
  /// value is stored as `0`.
  Future<void> setLayoutCellLimit(int limit) async {
    await _update(
      (current) => current.copyWith(layoutCellLimit: limit < 0 ? 0 : limit),
    );
  }

  /// Sets the most sinks a net may have and still be routed to every one
  /// (see [AppSettings.fanoutSummaryLimit]). `0` turns summary boxes off; a
  /// negative value is stored as `0`. The open scope is laid out again.
  Future<void> setFanoutSummaryLimit(int limit) async {
    await _update(
      (current) => current.copyWith(fanoutSummaryLimit: limit < 0 ? 0 : limit),
    );
  }

  /// Sets how a high-fanout net's hidden sinks are grouped into summary
  /// boxes (see [AppSettings.fanoutGroupBy]).
  Future<void> setFanoutGroupBy(FanoutGroupBy groupBy) async {
    await _update((current) => current.copyWith(fanoutGroupBy: groupBy));
  }

  /// Sets how long one Yosys elaboration may run (see
  /// [AppSettings.elaborationTimeLimit]). Takes effect on the next
  /// elaboration.
  Future<void> setElaborationTimeLimit(ElaborationTimeLimit limit) async {
    await _update((current) => current.copyWith(elaborationTimeLimit: limit));
  }

  /// Turns the native gate-level reader on or off
  /// ([AppSettings.nativeGateLevelReader]). Off sends every design through
  /// Yosys, as before the reader existed.
  Future<void> setNativeGateLevelReader({required bool enabled}) async {
    await _update(
      (current) => current.copyWith(nativeGateLevelReader: enabled),
    );
  }

  /// Persists a new [PanelLayoutState]. Called by `PanelLayoutNotifier`
  /// whenever the user toggles a side panel or drag-resizes a splitter.
  Future<void> updatePanelLayout(PanelLayoutState layout) async {
    await _update((current) => current.copyWith(panelLayout: layout));
  }

  /// Helper: load current state (resolving the async load if needed), apply
  /// [mutator], persist, and refresh the notifier state.
  Future<void> _update(
    AppSettings Function(AppSettings current) mutator,
  ) async {
    final service = ref.read(settingsServiceProvider);
    final current = state.value ?? const AppSettings.defaults();
    final updated = mutator(current);
    if (updated == current) return;
    state = AsyncData(updated);
    await service.save(updated);
  }
}
