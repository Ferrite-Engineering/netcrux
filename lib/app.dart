// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async' show unawaited;
import 'dart:io' show stderr, stdout;

import 'package:crux_a11y/crux_a11y.dart' show CruxRoutedContent;
import 'package:crux_about_dialog/crux_about_dialog.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart'
    show
        cruxCxpDesktopHost,
        cruxCxpLaunchSettingsProvider,
        loadCruxCxpLaunchSettings;
import 'package:crux_eula/crux_eula.dart';
import 'package:crux_file_dialogs/crux_file_dialogs.dart';
import 'package:crux_issue_reporter/crux_issue_reporter.dart';
import 'package:crux_keybindings/crux_keybindings.dart'
    show installLinuxKeyEventRepair;
import 'package:crux_license/crux_license.dart';
import 'package:crux_linux_integration/crux_linux_integration.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:crux_settings_ui/crux_settings_ui.dart'
    show CruxPolicyLockScope, kCruxPolicyLockNoteEn;
import 'package:crux_single_instance/crux_single_instance.dart'
    show SingleInstance, SingleInstanceDelivered, SingleInstancePrimary;
import 'package:crux_telemetry/crux_telemetry.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:crux_updates/crux_updates.dart';
import 'package:crux_window_chrome/crux_window_chrome.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:netcrux/app_router.dart';
import 'package:netcrux/core/about/netcrux_vendored_licenses.dart';
import 'package:netcrux/core/cli/cli_arg_parser.dart';
import 'package:netcrux/core/cli/cli_launch_intent_provider.dart';
import 'package:netcrux/core/eula/netcrux_eula_storage.dart';
import 'package:netcrux/core/issue_reporter/netcrux_issue_reporter_strings.dart';
import 'package:netcrux/core/platform/netcrux_linux_desktop_app.dart';
import 'package:netcrux/core/platform_utils.dart';
import 'package:netcrux/core/policy/netcrux_policy_keys.dart';
import 'package:netcrux/core/providers/layered_overrides.dart';
import 'package:netcrux/core/shortcuts/netcrux_action.dart';
import 'package:netcrux/core/telemetry/netcrux_telemetry_storage.dart';
import 'package:netcrux/core/telemetry/netcrux_telemetry_strings.dart';
import 'package:netcrux/core/theme/netcrux_theme.dart';
import 'package:netcrux/core/theme/netcrux_theme_tokens.dart';
import 'package:netcrux/core/updates/netcrux_update_strings.dart';
import 'package:netcrux/core/web/web_launch_params.dart';
import 'package:netcrux/core/web/web_launch_params_provider.dart';
import 'package:netcrux/core/web/window_location.dart';
import 'package:netcrux/domain/enums/netlist_reader_choice.dart';
import 'package:netcrux/domain/models/workspace/netcrux_tab_payload.dart';
import 'package:netcrux/features/beta_expiry/widgets/beta_expiry_gate.dart';
import 'package:netcrux/features/eula/netcrux_eula_overrides.dart';
import 'package:netcrux/features/issue_reporter/netcrux_issue_reporter_overrides.dart';
import 'package:netcrux/features/menu_bar/widgets/desktop_menu_bar.dart';
import 'package:netcrux/features/remote/netcrux_cxp_overrides.dart';
import 'package:netcrux/features/settings/open_license_settings.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/features/telemetry/netcrux_editor_host_overrides.dart';
import 'package:netcrux/features/telemetry/netcrux_telemetry_overrides.dart';
import 'package:netcrux/features/update/netcrux_update_overrides.dart';
import 'package:netcrux/features/workspace/screens/workspace_screen.dart';
import 'package:netcrux/features/workspace/services/active_tab_navigator.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/netcrux_color_theme_bootstrap.dart';
import 'package:netcrux/plugins/extra_localizations_delegates_provider.dart';
import 'package:netcrux/plugins/policy_lock_message_provider.dart';
import 'package:netcrux/services/cli/cli_args.dart';
import 'package:netcrux/services/file_open/incoming_document_service.dart';
import 'package:netcrux/services/host_bridge/editor_host_providers.dart';
import 'package:netcrux/services/host_bridge/host_bridge.dart';
import 'package:netcrux/services/links/bring_window_forward.dart';
import 'package:netcrux/services/links/incoming_link_service.dart';
import 'package:netcrux/services/links/netcrux_link.dart';
import 'package:netcrux/services/links/netcrux_link_providers.dart';
import 'package:netcrux/services/links/single_instance_handoff.dart';
import 'package:netcrux/services/logging/severe_log_stderr_sink.dart';
import 'package:netcrux/services/remote/cxp/netcrux_cxp_binding.dart';
import 'package:netcrux/services/workspace/netcrux_pane_overrides.dart';
import 'package:netcrux/services/workspace/netcrux_tab_overrides.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_codec.dart';
import 'package:netcrux/services/workspace/netcrux_workspace_notifier.dart';
import 'package:netcrux/services/workspace/tab_container_manager_holder.dart';
import 'package:netcrux/services/yosys/netlist_reader_provider.dart';
import 'package:netcrux/services/yosys/yosys_executable_provider.dart';
import 'package:netcrux/shared/widgets/workspace_managers_scope.dart';
import 'package:netcrux/shared/widgets/yosys_process_reaper.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart'
    show getApplicationSupportDirectory;

/// Root-scope overrides that every host of [NetcruxApp] must install.
///
/// Two `crux_shared` packages deliberately ship a **throwing** default so an
/// unwired product fails at composition rather than silently misbehaving —
/// `cruxUpdateConfigProvider` (no manifest, no product name) and
/// `cruxIssueReporterConfigProvider` (which repository would the report go
/// to?). [NetcruxApp] mounts the update banner and the screenshot boundary
/// from `MaterialApp.builder`, so anything that mounts the root widget —
/// `bootstrap`, and the widget tests that build their own root container —
/// needs these bound.
///
/// Collected here rather than inlined in `bootstrap` so a test cannot boot a
/// half-wired app and discover the gap as an unrelated-looking provider
/// exception.
final List<Override> netcruxAppOverrides = <Override>[
  // `crux_updates`: the manifest configuration, build info, the persisted
  // auto-check setting, the URL launcher, and both halves of the
  // observed-server-time loop that hardens beta expiry against a device-clock
  // rollback.
  ...netcruxUpdateOverrides,
  // `crux_issue_reporter`: the GitHub target, build info, and the
  // privacy-scrubbed session contributor. The overlay's extra "Pro State"
  // category arrives via `cruxIssueReporterDataProviderProvider`, whose
  // open-core default contributes nothing.
  ...netcruxIssueReporterOverrides,
  // `crux_audit`: the product id stamped into every audit event this
  // installation records. One JSONL file holds four products' events and this
  // is what makes it filterable — the same string the policy namespace uses,
  // so filtering the log and writing `.crux-policy.json` share one vocabulary.
  // Emission is unconditional; the SINK is what an administrator gates, and it
  // is `NoopAuditSink` until one sets `suite.audit.path`.
  cruxAuditProductIdProvider.overrideWithValue(NetCruxPolicyKeys.productId),
  // `crux_telemetry`: the product slug, the consent/installation-id store,
  // the URL launcher, the app version, the form-factor derivation, and the
  // locale. `cruxTelemetryConfigProvider` has no default binding, so anything
  // that touches the telemetry graph — including every workspace mutation —
  // needs these bound, which is why they live in the list every host installs
  // rather than inline in `bootstrap`.
  // Bind the EULA gate's persistence and quit path. Acceptance is required at
  // every edition, Open Core included (EULA 2.1).
  ...netcruxEulaOverrides,
  ...netcruxTelemetryOverrides,
  // The shared CXP lifecycle: who NetCrux is, what it does when a peer asks,
  // its version, the organization's peer filter and the outbound-send
  // observer. The settings loaded before `runApp` are bound by `bootstrap`.
  ...netcruxCxpOverrides,
];

/// Starts capturing diagnostics. Idempotent under hot restart.
///
/// The issue reporter's ring buffer takes every log record, and uncaught
/// framework and async errors are routed into the log (the console dumps are
/// preserved), so a failure during the session lands in a bug report. The
/// buffer is memory only, though; off the web, [SevereLogStderrSink] also
/// writes SEVERE records to stderr, the one trace a release build leaves once
/// the session is gone. [stderrSink] replaces the process-wide sink in tests.
@visibleForTesting
void attachDiagnosticSinks({SevereLogStderrSink? stderrSink}) {
  CruxIssueReporterLogBuffer.instance
    ..attachToLogging()
    ..captureFlutterErrors();
  if (!kIsWeb) (stderrSink ?? SevereLogStderrSink.instance).attach();
}

/// Releases the single-instance claim on an orderly quit; set by [bootstrap]
/// when this process is the running instance.
AppLifecycleListener? _singleInstanceExitListener;

/// Forgets this installation's EULA acceptance when [args] carry
/// `--reset-eula`, so the agreement is presented again on this launch.
///
/// A testing affordance: once accepted, the agreement never returns until
/// `kCruxEulaVersion` changes, which makes the one surface with legal weight
/// the hardest to review twice. [storage] replaces the product store in tests.
@visibleForTesting
Future<void> resetEulaIfRequested(
  List<String> args, {
  CruxEulaStorage storage = const NetcruxEulaStorage(),
}) async {
  if (args.contains('--reset-eula')) {
    await resetCruxEulaAcceptance(storage);
  }
}

/// Entry-point body shared by the open-core `lib/main.dart` and the
/// Pro overlay's `lib/main.dart`. Open-core calls
/// `bootstrap(args: args)`; the Pro overlay calls
/// `bootstrap(args: args, extraOverrides: proOverrides)` to layer Pro/
/// Enterprise provider implementations on top without forking the bootstrap
/// logic.
///
/// CLI args are parsed by [CliArgParser] and the result is published into
/// [cliLaunchIntentProvider] so feature code reads it via Riverpod rather
/// than a global. The Welcome screen consults the provider on first build
/// to decide whether to land on `/` or auto-navigate into the project
/// viewer once that path is wired up.
///
/// [extraOverrides] are root-scope overrides; [extraTabOverrides] are
/// appended to every per-tab container's override list (after
/// [netcruxTabOverridesFactory], so later overrides win) via
/// [TabContainerManager]. The Pro overlay uses the tab hook to scope its own
/// providers per-tab — e.g. an analysis service whose `ref` must resolve the
/// active tab's `loadedNetlistProvider`. A root-scope override of such a
/// provider silently reads the root container's empty project instead of the
/// loaded design — the recurring per-tab scope-leak class. Per-tab services
/// belong in [extraTabOverrides].
///
/// [linuxDesktopApp] is the running binary's freedesktop identity, written
/// into the AppImage desktop entry on first run. Null means open core's
/// ([netcruxLinuxDesktopApp]); the Pro overlay passes its own. Nullable
/// rather than defaulted because the identity carries declared MIME types,
/// which validate their arguments and so cannot be `const`.
///
/// Mirrors the pattern WaveCrux documents in its `docs/ARCHITECTURE.md`
/// §10 (Extension Points). When adding extension-point providers, follow the
/// open-core-first rule: define the interface and a default implementation
/// here in the open-core repo, then add the Pro override in the overlay.
///
/// A launch that carries a `netcrux://` link (Windows and Linux start the app
/// with the link as its argument) is that link and nothing else: every other
/// argument is dropped before anything reads the command line
/// ([NetCruxLaunchArgs]). When another instance is running, the link is
/// handed to it and this process exits ([claimSingleInstance]).
/// [singleInstance] replaces the platform's claim and switches it on for any
/// host; tests only.
Future<void> bootstrap({
  List<String> args = const [],
  List<Override> extraOverrides = const [],
  List<Override> extraTabOverrides = const [],
  LinuxDesktopApp? linuxDesktopApp,
  @visibleForTesting void Function(int code) exitProcess = cruxExit,
  @visibleForTesting
  IncomingDocumentService incomingDocuments = const IncomingDocumentService(),
  @visibleForTesting SingleInstance? singleInstance,
}) async {
  // A link carrying a quote can break out of the registered command's quoting
  // on Windows and smuggle `--reset`, `--yosys-path` or a file in after it, so
  // a launch with a link keeps the link alone.
  final launch = NetCruxLaunchArgs.split(args);
  final argv = launch.args;

  // `--help` / `-h` short-circuits before the platform binding so the
  // ergonomic `netcrux --help` prints usage on stdout and exits cleanly,
  // matching every other CLI tool an HDL engineer reaches for. Mirrors
  // WaveCrux's contract (wavecrux/lib/app.dart).
  if (argv.contains('--help') || argv.contains('-h')) {
    // ignore: avoid_print, intentional CLI help output
    print(cliHelpText());
    // Returning is not enough: a desktop runner creates its window at launch
    // and keeps its event loop running after `main` returns, so the process
    // would never end. Flush the usage text, then exit.
    await stdout.flush();
    exitProcess(0);
    return;
  }

  // `--version` is answered the same way. The desktop runners on Linux and
  // Windows print it themselves before the engine starts, so this branch is
  // the macOS answer and the fallback for any other embedder. The version is
  // the running bundle's own (the Pro build's, under the Pro entry point).
  if (argv.contains('--version')) {
    WidgetsFlutterBinding.ensureInitialized();
    final info = await PackageInfo.fromPlatform();
    // ignore: avoid_print, intentional CLI version output
    print(cliVersionLine(info.version));
    await stdout.flush();
    exitProcess(0);
    return;
  }

  // Windows and Linux start a new process for every link. When another
  // instance is running, this launch hands its link over and ends before a
  // window is shown; the running instance opens the link and comes forward.
  // macOS delivers the link to the running application itself, and the
  // browser has no scheme, so there the claim is skipped.
  final claim = await claimSingleInstance(
    desktopApp: linuxDesktopApp ?? netcruxLinuxDesktopApp,
    launchLinks: launch.links,
    singleInstance: singleInstance,
  );
  if (claim is SingleInstanceDelivered) {
    exitProcess(0);
    return;
  }
  if (claim is SingleInstancePrimary) {
    // Each link a later launch forwards brings the window in front as it
    // arrives, whenever the app first listens to the stream.
    IncomingLinkService.attachForwardedLinks(
      claim.links.map((link) {
        unawaited(bringWindowForward());
        return link;
      }),
    );
  }

  WidgetsFlutterBinding.ensureInitialized();
  // The running instance gives up its claim on an orderly quit, so the next
  // launch finds no socket, advert or lock left behind. This call is also
  // what keeps the claim's lock held at all in a release build: see
  // [releaseSingleInstanceOnExit] before removing it.
  if (claim is SingleInstancePrimary) {
    _singleInstanceExitListener?.dispose();
    _singleInstanceExitListener = releaseSingleInstanceOnExit(claim);
  }
  // Over X forwarding from XQuartz the engine reads Backspace, Escape, Return
  // and Tab as printable keys; this turns them back into the control keys.
  installLinuxKeyEventRepair();
  // Every file dialog goes through the suite's owned pickers: on Windows the
  // dialog is owned by the app's window, so it can never open behind it; on
  // Linux the runner draws it with GTK, because file_picker's own dialogs need
  // a desktop session's DBus portal, which a remotely displayed host often
  // lacks. Elsewhere file_picker is unchanged.
  useCruxFileDialogs();

  // `--reset-telemetry-consent` puts this installation back to "never
  // answered", so the one-time disclosure mounts again this launch rather than
  // next one. A testing affordance: the dialog is deliberately
  // once-per-installation, which makes it the surface hardest to see twice.
  //
  // Before the container is built, because `TelemetryConsentStore` starts
  // reading the persisted value the moment anything touches the telemetry
  // graph. The installation id is left alone — see `resetTelemetryConsent`.
  if (argv.contains('--reset-telemetry-consent')) {
    await resetTelemetryConsent(const NetcruxTelemetryStorage());
  }
  // `--reset-eula` does the same for the licence agreement, which is gated
  // once per installation on `kCruxEulaVersion`. Before the container is
  // built for the same reason: the acceptance store reads the persisted
  // version the moment the gate first asks.
  await resetEulaIfRequested(argv);
  // Start capturing diagnostics before the first provider is constructed, so
  // an early-startup warning (a failed workspace restore, a Yosys probe
  // failure) is already captured by the time a user opens the issue reporter.
  attachDiagnosticSinks();
  // Flutter builds LicenseRegistry from every pub package's LICENSE file,
  // which misses anything vendored: the elkrs layout engine is compiled in,
  // not a package, and EPL-2.0 §3.1(b) is the obligation that most needs to be
  // visible. Registering here (a stream factory, so the asset is read only
  // if the user opens the license page) puts it alongside the rest.
  registerCruxVendoredLicenses(kNetcruxVendoredLicenses);
  // JetBrains Mono, the face of every technical value, ships inside
  // crux_theme under the SIL Open Font License, which asks that its text go
  // with every copy.
  cruxRegisterBundledFontLicenses();
  // Suite-shared launch recovery flags (`--reset` / `--no-restore`),
  // parsed by the WaveCrux-ported `services/cli/cli_args.dart` module and
  // stripped before [CliArgParser] runs — its flag-stripping heuristic
  // would otherwise swallow the positional that follows a bare boolean
  // flag (`netcrux --reset top.v` must still open `top.v`).
  final launchFlags = parseCliArgs(argv);
  final launchArgs = stripLaunchFlags(argv);
  const parser = CliArgParser();
  // A document macOS launched the app to open (a Finder double-click) takes
  // the same route as that path on the command line, when the command line
  // names nothing itself.
  final launchIntent = await parser.parseLaunch(
    launchArgs,
    openedDocument: incomingDocuments.initialDocument,
  );
  final yosysOverride = parser.yosysPathOverride(launchArgs);
  final readerFlag = parser.netlistReaderOverride(launchArgs);
  final readerOverride = NetlistReaderChoice.parse(readerFlag);
  if (readerFlag != null && readerOverride == null) {
    stderr.writeln(
      'NetCrux: ignoring --netlist-reader=$readerFlag '
      '(expected yosys or native).',
    );
  }

  // `--reset` is the documented escape hatch for a session so corrupt it
  // wedges startup: wipe the auto-managed workspace.json and every per-tab
  // session sidecar, then launch into an empty workspace. Runs BEFORE the
  // root container exists so the workspace notifier's first load sees
  // nothing to restore. Scoped to session state — settings, keymap, and
  // recent files are kept. No-op on web (no on-disk session there).
  if (!kIsWeb && launchFlags.reset) {
    final workspaceService = WorkspaceService<NetcruxTabPayload>(
      codec: const NetcruxWorkspaceCodec(),
    );
    await workspaceService.clear();
    await workspaceService.clearAllSidecars();
    // ignore: avoid_print, intentional CLI confirmation on stdout
    print('NetCrux: cleared saved session and workspace state (--reset).');
  }
  // On web, parse `window.location.search` + `window.location.hash`
  // for the `?json=…`, `#scope=…`, `#sig=…` deep-link contract. On
  // desktop the stub returns [WebLaunchParams.empty], so the workspace's
  // `?json=` launch step has nothing to open. The conditional
  // import in `window_location.dart` selects the right impl.
  final webLaunch = kIsWeb ? readWebLaunchParams() : WebLaunchParams.empty;
  // Construct the root ProviderContainer ourselves so the per-tab and
  // per-pane TabContainerManager / PaneContainerManager instances can
  // parent their child containers under it. The container is then
  // handed off to UncontrolledProviderScope, which never disposes it
  // — bootstrap owns the container for the app's lifetime.
  // Register the suite-shared chrome token catalog so Settings →
  // Appearance and `.crux-theme.json` packs resolve every chrome token
  // id to a registered descriptor.
  registerNetcruxThemeTokens();

  // The saved CXP settings, loaded before the container exists so a launch with
  // CXP off never starts the server or writes a manifest, even briefly. Desktop
  // only: a browser (and a phone) runs no CXP server.
  final cxpLaunchSettings = cruxCxpDesktopHost()
      ? await loadCruxCxpLaunchSettings(kNetcruxCxpBinding)
      : null;
  // Which editor, if any, hosts this build, read before the container exists:
  // the extension's page shim sets the marker before `main.dart.js` runs, and
  // the overrides below are a startup decision, not a watch. Off the web the
  // conditional export answers `none` without touching anything.
  final editorHostKind = HostBridgeChannel.detectHostKind();
  final rootContainer = ProviderContainer(
    // Open-core overrides first, then the Pro overlay's. An overlay entry
    // for a provider the open core also binds replaces the open-core entry
    // (layeredOverrides) instead of appearing twice, which Riverpod refuses.
    overrides: layeredOverrides(<Override>[
      if (cxpLaunchSettings != null)
        cruxCxpLaunchSettingsProvider.overrideWithValue(cxpLaunchSettings),
      cliLaunchIntentProvider.overrideWithValue(launchIntent),
      if (launch.links.isNotEmpty)
        initialNetCruxLinksProvider.overrideWithValue(launch.links),
      cliYosysPathOverrideProvider.overrideWithValue(yosysOverride),
      cliNetlistReaderOverrideProvider.overrideWithValue(readerOverride),
      webLaunchParamsProvider.overrideWithValue(webLaunch),
      // Under an editor host: the host kind, and no telemetry, consent
      // disclosure or update checks of the page's own. See the function.
      ...netcruxEditorHostOverrides(editorHostKind),
      // `--no-restore` skips this launch's workspace rehydration without
      // deleting anything: the injected restore gate short-circuits
      // `shouldRestoreOnLaunch` so `workspace.json` is never loaded (and
      // stays untouched on disk for the next normal launch).
      if (launchFlags.noRestore)
        netcruxWorkspaceProvider.overrideWith(
          () => NetcruxWorkspaceNotifier(restoreGate: () async => false),
        ),
      // Bridge NetCrux persistence (AppSettings.core.activeThemeName +
      // themeOverrides) into crux_theme's cruxColorThemeProvider, exactly
      // as WaveCrux does. Spread before extraOverrides so the Pro overlay
      // can layer its own override on top per the open-core conflict
      // semantics.
      netcruxCruxColorThemeOverride,
      ...netcruxAppOverrides,
    ], extraOverrides),
  );
  final tabContainerManager = TabContainerManager(
    rootContainer: rootContainer,
    // The Pro overlay's `extraTabOverrides` spread AFTER the open-core
    // list so later overrides win, matching the root-container conflict
    // semantics above. Open-core passes an empty list.
    overridesFactory: (tabId) =>
        layeredOverrides(netcruxTabOverridesFactory(tabId), extraTabOverrides),
  );
  final paneContainerManager = PaneContainerManager(
    rootContainer: rootContainer,
    overridesFactory: netcruxPaneOverridesFactory,
  );
  // Publish the tab-container manager to root-scope providers (the
  // active-tab action-flags mirror behind `netcruxActionContextProvider`
  // needs to reach the active tab's container from the root). Must happen
  // before `runApp` so no provider ever observes the unset holder.
  rootContainer.read(tabContainerManagerHolderProvider).manager =
      tabContainerManager;
  // Register both container managers as structural scope reconcilers.
  // `WorkspaceNotifier` emits a snapshot of the live tab/pane ids after
  // every state transition and each manager prunes itself against it.
  // Without this, closing a tab never disposes its `ProviderContainer`
  // — every provider, subscription, and timer it holds survives for the
  // process lifetime — and, worse, because tab ids round-trip through
  // the workspace document, reloading a workspace can hand a revived id
  // the dead tab's container and bleed its state into the new tab.
  // Eviction is a property of the workspace's shape rather than a call
  // each site has to remember.
  //
  // The tab navigators go FIRST: a closing tab's dialogs are still mounted
  // under that tab's container until the next frame, so they are popped (their
  // futures complete) before the container manager disposes it.
  rootContainer.read(netcruxWorkspaceProvider.notifier)
    ..addScopeReconciler(rootContainer.read(tabNavigatorsProvider))
    ..addScopeReconciler(tabContainerManager)
    ..addScopeReconciler(paneContainerManager);

  // Say which policy file won, or that one was refused
  // (<https://edacrux.app/policy-reference#failures>). Without this call a
  // file whose signature fails is refused **silently**: from inside a running
  // app a refused policy and an absent one are indistinguishable, and telling
  // those two apart is the whole point of the distinction. A refusal means the
  // administrator's policy is not in force, so saying nothing is fail-open with
  // no signal.
  //
  // The two halves land in different places and `reportPolicyLoad` decides
  // which — a refusal CANNOT reach the audit sink, because the sink's path
  // comes from `suite.audit.path`, which comes from the file that was just
  // refused. See `crux_license`'s `PolicyReportDestination`.
  //
  // Here rather than in the Pro overlay: the policy file is honoured at every
  // tier for the day-one keys, so an open-core seat pointed at a bad file has
  // to be told too.
  reportPolicyLoad(
    result: rootContainer.read(cruxPolicyProvider),
    // Names any key the administrator set that this build does not act on.
    productId: NetCruxPolicyKeys.productId,
    recorder: rootContainer.read(cruxAuditRecorderProvider),
  );

  // Windows/Linux only: switch the window to frameless (TitleBarStyle.hidden)
  // and show it once ready, so the in-window VS Code-style title bar drawn by
  // DesktopMenuBar replaces the OS title bar. No-op / never invoked elsewhere
  // (macOS keeps its native menu and the runner's frame autosave; web has no
  // window).
  //
  // The window reopens at the size and place it had when it closed: the
  // geometry is peeked from workspace.json's extras (side-effect free, before
  // the workspace provider hydrates) and fitted to the connected displays
  // before the first show. `--reset` has just deleted that document and opens
  // at the default, centred.
  await initDesktopWindowChrome(
    restoreFrom: launchFlags.reset
        ? null
        : () => peekPersistedWindowBounds(
            directoryFactory: getApplicationSupportDirectory,
          ),
  );

  // AppImage first-run desktop self-integration (Linux/Wayland): write the
  // host-side .desktop + hicolor icons so GNOME/Ubuntu matches this window's
  // app_id to its dock icon. Inert off Linux and off AppImage; never throws.
  // The identity is the running binary's — open core's by default, the
  // overlay's when the overlay passes its own.
  await maybeIntegrateDesktopEntry(linuxDesktopApp ?? netcruxLinuxDesktopApp);

  // Start the editor-host bridge so an extension host can drive this build
  // from the first frame. A no-op when nothing hosts the build, which is why
  // it needs no guard. See lib/services/host_bridge/editor_host_bridge.dart.
  rootContainer.read(editorHostBridgeProvider);
  // The editor's colors, applied for this session only.
  bindEditorHostTheme(rootContainer);

  runApp(
    UncontrolledProviderScope(
      container: rootContainer,
      child: WorkspaceManagersScope(
        tabContainerManager: tabContainerManager,
        paneContainerManager: paneContainerManager,
        child: const NetcruxApp(),
      ),
    ),
  );
}

/// Root widget that wires the NetCrux theme, localization, and routing
/// into a [MaterialApp.router]. The Welcome screen lives at `/`; future
/// routes (project viewer, settings, about) are registered in
/// [appRouterProvider].
class NetcruxApp extends ConsumerWidget {
  /// Creates the root application widget.
  const NetcruxApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    final extraDelegates = ref.watch(extraLocalizationsDelegatesProvider);
    // Apply the persisted UI language (Appearance → Language). Without this,
    // CoreSettings.locale is persisted but never applied, and the four shipped
    // translations are unreachable except via the OS language.
    final localeTag = ref.watch(
      appSettingsProvider.select((s) => s.value?.core.locale),
    );
    final locale = _toLocale(localeTag ?? 'en');
    // Drive the Material brightness from the active preset (so picking
    // WaveCrux Light flips the chrome to light, Solarized Dark to dark,
    // etc.) and apply the preset's chrome tokens onto the base NetCrux
    // theme. See applyChromeTokens in package:crux_theme/crux_theme.dart.
    final cruxColorTheme = ref.watch(cruxColorThemeProvider);
    final chromeExt = CruxThemeExtension(theme: cruxColorTheme);
    final themeMode = themeModeFromBrightness(cruxColorTheme);
    // The extensions are merged, not replaced: the base theme carries the
    // Crux Desktop marker the toast and form components read.
    ThemeData withChrome(ThemeData base) {
      final kept = base.extensions.values.toList();
      return applyChromeTokens(
        base.copyWith(extensions: [...kept, chromeExt]),
        chromeExt,
      );
    }

    final lightTheme = withChrome(NetcruxTheme.light());
    final darkTheme = withChrome(NetcruxTheme.dark());
    // High-contrast variants are selected by MaterialApp when the OS
    // "increase contrast" accessibility setting is on (MediaQuery.highContrast),
    // hardening the seed-derived borders to fully-opaque outline colors.
    final highContrastLightTheme = withChrome(NetcruxTheme.highContrastLight());
    final highContrastDarkTheme = withChrome(NetcruxTheme.highContrastDark());
    // Wrap the MaterialApp in WorkspaceLifecycleObserver so the auto-saved
    // workspace.json gets flushed on AppLifecycleState.paused / detached
    // (mobile background or desktop close). The observer reads
    // `netcruxWorkspaceProvider`'s notifier and calls flushPendingSave().
    return YosysProcessReaper(
      child: WorkspaceLifecycleObserver<NetcruxTabPayload>(
        provider: netcruxWorkspaceProvider,
        child: MaterialApp.router(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          onGenerateTitle: (context) => L10N.of(context).appTitle,
          theme: lightTheme,
          darkTheme: darkTheme,
          highContrastTheme: highContrastLightTheme,
          highContrastDarkTheme: highContrastDarkTheme,
          themeMode: themeMode,
          localizationsDelegates: [
            L10N.delegate,
            cruxMaterialLocalizationsDelegate,
            GlobalWidgetsLocalizations.delegate,
            cruxCupertinoLocalizationsDelegate,
            ...extraDelegates,
          ],
          supportedLocales: L10N.supportedLocales,
          locale: locale,
          routerConfig: router,
          builder: _buildAppChrome,
        ),
      ),
    );
  }

  /// Wraps the routed content in the app-wide chrome that must sit *inside*
  /// `MaterialApp` (so `L10N.of` and the localization delegates resolve) but
  /// *above* the router's content.
  ///
  /// Layering, outermost first:
  ///
  /// 1. A nested [ProviderScope] supplying the localized string bundles for
  ///    the two `crux_shared` packages that render user-visible copy. Both
  ///    interfaces need `L10N.of(context)`, which the root container built by
  ///    `bootstrap` cannot reach. Neither provider has dependents inside its
  ///    package beyond the widgets read here, so scoping them does not move
  ///    `updateStatusProvider` (and its launch/periodic timer) off the root.
  /// 2. [CruxPolicyLockScope], the one mount of the policy-lock sentence
  ///    (localized by the overlay through [policyLockMessageProvider]),
  ///    above the root navigator so dialogs see it too.
  /// 3. The screenshot [RepaintBoundary] the beta issue reporter captures.
  ///    Placed above the banners so a report shows exactly what the user saw,
  ///    banners included.
  /// 4. [BetaExpiryGate], so a blocking expiry modal covers the update banner
  ///    — an expired build must not offer a second, competing call to action.
  /// 5. [UpdateBanner], the dismissible "a newer NetCrux is available" strip.
  /// 6. [DesktopMenuBar], which wraps *every* route rather than living inside
  ///    `WorkspaceScreen`. On Windows/Linux it draws the frameless window's
  ///    title bar and its min/maximize/close caption buttons, so mounting it
  ///    inside a screen meant navigating to /settings removed the title bar
  ///    and left no way to close the window with the mouse. Menu items
  ///    dispatch by firing a [NetcruxActionIntent] from the focused context,
  ///    which walks up to the `Actions` widget `ShortcutManagerWidget`
  ///    registers inside the workspace screen — the same path the keyboard
  ///    and command palette already use.
  static Widget _buildAppChrome(BuildContext context, Widget? child) {
    final l10n = L10N.of(context);
    final Widget app = ProviderScope(
      overrides: [
        cruxUpdateStringsProvider.overrideWithValue(NetcruxUpdateStrings(l10n)),
        cruxIssueReporterStringsProvider.overrideWithValue(
          NetcruxIssueReporterStrings(l10n),
        ),
        // The consent surfaces render their own copy, so the disclosure needs
        // the NetCrux ARB bundle exactly the way the update banner does — and
        // for the same reason it cannot live in the root container built by
        // `bootstrap`, which has no `BuildContext`.
        cruxTelemetryStringsProvider.overrideWithValue(
          NetcruxTelemetryStrings(l10n),
        ),
      ],
      child: Consumer(
        builder: (context, ref, _) => CruxPolicyLockScope(
          // Above the root navigator, so a locked control in a dialog reads
          // the same localized sentence as one in Settings.
          message:
              ref.watch(policyLockMessageProvider)?.call(context) ??
              kCruxPolicyLockNoteEn,
          child: RepaintBoundary(
            key: ref.watch(cruxAppScreenshotBoundaryKeyProvider),
            child: DesktopMenuBar(
              onAction: _dispatchFromMenu,
              child: BetaExpiryGate(
                // Below the expiry gate so an expired build's blocking modal
                // still wins — an expired build has nothing to collect and the
                // user can do nothing about it — and above the update banner so
                // the one-time disclosure is not competing for the top of the
                // window with an update prompt. Renders its child untouched for
                // the whole beta: without the dev flag it never mounts at all.
                child: CruxEulaGate(
                  // OUTSIDE the telemetry disclosure, and that ordering is not a
                  // preference. The disclosure asks for consent to a term the
                  // EULA itself defines (EULA 8), so collecting it first would
                  // have the user answering a question about a contract they had
                  // not been shown. It is also the only ordering under which the
                  // EEA/UK/CH/KR opt-in default is defensible.
                  //
                  // Inside the expiry gate, on the same rule that puts the
                  // disclosure there: an expired build has nothing to license.
                  //
                  // Not localized — see CruxEulaStrings. The agreement is
                  // executed in English, so its chrome stays English rather than
                  // implying a translated contract exists.
                  isPhoneLayout: !isDesktopPlatform,
                  // The extension hosting the viewer is licensed on its own
                  // listing; the page inside it presents no second agreement.
                  // This suppresses the surface and records nothing: it is not
                  // an acceptance.
                  presentAgreement: !ref.watch(isEditorHostedProvider),
                  child: TelemetryConsentGate(
                    // NetCrux's own layout idiom, handed to the shared widget
                    // rather than re-derived inside it. `isDesktopPlatform` is
                    // the single bit every adaptive surface in this app reads, so
                    // the sheet presentation appears exactly where `openAdaptive`
                    // would push a route instead of showing a dialog.
                    isPhoneLayout: !isDesktopPlatform,
                    // The package defaults are the desktop Material values and
                    // already clear the 44 dp consent floor; NetCrux has no
                    // device-metrics system of its own to feed in.
                    child: UpdateBanner(
                      // The licence-expiry strip (crux_license): below the
                      // update prompt, inside the agreement and the expiry
                      // gate, which outrank it. Shows nothing in an open-core
                      // build; the Pro overlay supplies the status and strings.
                      child: CruxLicenseExpiryGate(
                        onOpenLicenseSettings: _openLicenseSettings,
                        // Its own semantics container, so a route's modal
                        // barrier does not hide the strips above from a
                        // screen reader.
                        child: CruxRoutedContent(child: child),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Windows/Linux: restore the drop shadow + drag-to-resize edges the
    // frameless window loses. No-op wrapper elsewhere.
    if (!useCustomWindowChrome) return app;
    // And record the window geometry into the workspace document: debounced
    // on every resize, move or maximize, and once more on a window close
    // (an exit request here) or a Quit (`saveWindowGeometryBeforeQuit`),
    // followed by a flush so it reaches the disk. No catch here: the
    // persister catches a failed write and writes the geometry again next
    // time, which a catch here would hide.
    return Consumer(
      builder: (context, ref, frame) => buildWindowGeometryPersister(
        onChanged: (bounds) =>
            ref.read(netcruxWorkspaceProvider.notifier).setWindowBounds(bounds),
        onClose: () =>
            ref.read(netcruxWorkspaceProvider.notifier).flushPendingSave(),
        child: frame!,
      ),
      child: buildWindowFrame(app),
    );
  }

  /// Opens Settings at the License category, for the licence-expiry strip,
  /// from the root navigator: the strip sits above it.
  static void _openLicenseSettings() {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    openLicenseSettings(context);
  }

  /// Routes a menu selection to the active screen's action handler.
  ///
  /// The menu bar sits above the router, so it cannot call
  /// `WorkspaceScreen._dispatchAction` directly. Firing the intent from the
  /// focused context walks up to the `Actions` widget the screen registers,
  /// landing on the same dispatcher the keyboard and palette use. Falls back
  /// to the root navigator's context when nothing holds focus (e.g. right
  /// after launch, before the canvas takes it).
  static void _dispatchFromMenu(NetcruxAction action) {
    // Quit must work on EVERY route. The intent round-trip below lands on
    // the Actions handler the WORKSPACE screen registers, so on the welcome
    // route a menu Quit silently no-oped (the app could only be quit from
    // the Dock). Handle it here, with the same semantics as the workspace
    // dispatcher's case: the window geometry is saved, then `cruxExit`, so
    // the session is recorded as ended cleanly before the process goes.
    if (action == NetcruxAction.quit) {
      unawaited(saveWindowGeometryBeforeQuit().whenComplete(cruxExit));
      return;
    }
    // Prefer the focused context so a screen-specific handler still wins,
    // but only when it actually resolves one: right after launch primary
    // focus sits on the route's modal focus scope, which is ABOVE the
    // screen's `Actions` widget, so the walk-up finds nothing and the
    // selection silently no-ops. Fall back to an anchor mounted BELOW that
    // `Actions` widget rather than to `rootNavigatorKey`, whose context is
    // the Navigator's own — above the routes, and so equally unreachable.
    final focusCtx = WidgetsBinding.instance.focusManager.primaryFocus?.context;
    final ctx =
        (focusCtx != null &&
            Actions.maybeFind<NetcruxActionIntent>(focusCtx) != null)
        ? focusCtx
        : workspaceActionsAnchorKey.currentContext;
    if (ctx == null) return;
    Actions.maybeInvoke<NetcruxActionIntent>(ctx, NetcruxActionIntent(action));
  }

  Locale _toLocale(String tag) => switch (tag) {
    'zh_CN' => const Locale.fromSubtags(languageCode: 'zh', countryCode: 'CN'),
    'ja' => const Locale('ja'),
    'ko' => const Locale('ko'),
    _ => const Locale('en'),
  };
}
