// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:netcrux/features/project/providers/loaded_netlist_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';
import 'package:netcrux/services/layout/elk_layout_service.dart';
import 'package:netcrux/services/yosys/sv_frontend_gap.dart';
import 'package:netcrux/services/yosys/yosys_unavailable_reason_text.dart';

/// Failure view shown on the schematic canvas when the project failed to
/// elaborate, or elaborated and the selected scope failed to lay out.
///
/// A [LayoutException] reads "Layout failed", since elaboration succeeded
/// (the hierarchy and the other views work), with a specific message naming
/// the file for a [LayoutFailureKind.engineUnavailable] failure (the native
/// library or the WebAssembly module did not load). Every other error is
/// wrapped
/// in a localized "Elaboration failed" envelope: known typed
/// [LoadedNetlistException] shapes render a localized, actionable message;
/// anything else gets a generic localized message. The raw
/// detail (Yosys stderr, an unclassified error's text) is tucked into an
/// expandable "Details" section so the envelope never leaks an exception
/// class name to the user.
///
/// A [LoadedNetlistErrorKind.missingModule] failure also offers "Show
/// missing modules as black boxes" when [onShowMissingModulesAsBlackBoxes]
/// is given, unless yosys-slang stopped at it
/// ([LoadedNetlistException.readBySlang]): that reader cannot draw a module
/// nothing defines, so the message asks for a definition instead.
///
/// A layout failure is announced, title and message, when the view shows or
/// its error changes: it replaces the progress view a person was waiting on.
class SchematicErrorView extends StatefulWidget {
  /// Creates an error view for [error].
  const SchematicErrorView({
    required this.error,
    this.onShowMissingModulesAsBlackBoxes,
    super.key,
  });

  /// The error surfaced by the elaboration/layout pipeline. A
  /// [LoadedNetlistException] is mapped to a per-[LoadedNetlistErrorKind]
  /// message; any other object falls back to the generic envelope.
  final Object error;

  /// Turns on the tab's project option to draw missing modules as black
  /// boxes, which elaborates again. Offered only for a
  /// [LoadedNetlistErrorKind.missingModule] failure the built-in reader
  /// reported.
  final VoidCallback? onShowMissingModulesAsBlackBoxes;

  @override
  State<SchematicErrorView> createState() => _SchematicErrorViewState();

  bool get _offersBlackBoxes =>
      onShowMissingModulesAsBlackBoxes != null &&
      error is LoadedNetlistException &&
      (error as LoadedNetlistException).kind ==
          LoadedNetlistErrorKind.missingModule &&
      !(error as LoadedNetlistException).readBySlang;

  /// Resolves the error into a localized title, a localized body and an
  /// optional raw detail string for the expandable section.
  (String title, String body, String? detail) _resolve(L10N l10n) {
    final e = error;
    if (e is LayoutException) {
      return (
        l10n.schematicLayoutErrorTitle,
        switch (e.kind) {
          LayoutFailureKind.engineUnavailable =>
            l10n.schematicLayoutErrorEngineUnavailable(
              e.engineFile ?? 'elk_ffi',
            ),
          LayoutFailureKind.other => l10n.schematicLayoutErrorGeneric,
        },
        e.message,
      );
    }
    final (body, detail) = _resolveElaboration(l10n, e);
    return (l10n.elaborationErrorTitle, body, detail);
  }

  /// The body and detail for an elaboration failure [e].
  (String body, String? detail) _resolveElaboration(L10N l10n, Object e) {
    if (e is LoadedNetlistException) {
      switch (e.kind) {
        case LoadedNetlistErrorKind.yosysUnavailable:
          // The reason code says which of four unrelated problems this
          // is; without it every one reads as "Yosys is not available"
          // and the raw code is left in the Details expander.
          final reason = yosysUnavailableReasonText(l10n, e.detail);
          return (reason ?? l10n.elaborationErrorYosysUnavailable, e.detail);
        case LoadedNetlistErrorKind.timeout:
          return (
            l10n.elaborationErrorTimeout(e.timeoutSeconds ?? 0),
            e.detail,
          );
        case LoadedNetlistErrorKind.nonZeroExit:
          // A known gap in Yosys's built-in reader is named, with the way
          // past it, rather than read as an error in the design.
          final gap = switch (e.frontendGap) {
            null => null,
            SvFrontendGap.returnStatement =>
              l10n.elaborationErrorSvFrontendReturn,
            SvFrontendGap.packageImport =>
              l10n.elaborationErrorSvFrontendImport,
            SvFrontendGap.nonConstantCast =>
              l10n.elaborationErrorSvFrontendCast,
          };
          if (gap != null) {
            return ('$gap ${l10n.elaborationErrorSvFrontendHint}', e.detail);
          }
          return (l10n.elaborationErrorNonZeroExit(e.exitCode ?? 0), e.detail);
        case LoadedNetlistErrorKind.missingModule:
          final module = e.missingModule;
          if (e.readBySlang && module != null) {
            return (l10n.elaborationErrorMissingModuleSlang(module), e.detail);
          }
          return (
            module == null
                ? l10n.elaborationErrorMissingModuleUnnamed
                : l10n.elaborationErrorMissingModule(module),
            e.detail,
          );
        case LoadedNetlistErrorKind.unknown:
          return (l10n.elaborationErrorGeneric, e.detail ?? e.message);
      }
    }
    return (l10n.elaborationErrorGeneric, e.toString());
  }
}

class _SchematicErrorViewState extends State<SchematicErrorView> {
  @override
  void initState() {
    super.initState();
    _announceLayoutFailure();
  }

  @override
  void didUpdateWidget(SchematicErrorView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.error != widget.error) _announceLayoutFailure();
  }

  void _announceLayoutFailure() {
    if (widget.error is! LayoutException) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final (title, body, _) = widget._resolve(L10N.of(context));
      announceCrux(context, '$title. $body', assertive: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10N.of(context);
    final (title, body, detail) = widget._resolve(l10n);
    final onShowMissingModulesAsBlackBoxes =
        widget.onShowMissingModulesAsBlackBoxes;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                color: theme.colorScheme.error,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              if (widget._offersBlackBoxes) ...[
                const SizedBox(height: 16),
                CruxButton(
                  key: const ValueKey<String>('showMissingModulesAsBlackBoxes'),
                  variant: CruxButtonVariant.primary,
                  onPressed: onShowMissingModulesAsBlackBoxes,
                  label: l10n.elaborationErrorShowBlackBoxes,
                ),
              ],
              if (detail != null && detail.isNotEmpty) ...[
                const SizedBox(height: 12),
                _ErrorDetail(detail: detail),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Expandable, secondary-styled view of an error's raw detail text
/// (Yosys stderr, an unclassified error's `toString`). Collapsed by
/// default so the envelope stays clean; the monospace body is selectable
/// for copy/paste into a bug report.
class _ErrorDetail extends StatelessWidget {
  const _ErrorDetail({required this.detail});

  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      // Strip the default divider lines so the expander reads as a quiet
      // secondary affordance rather than a heavy list row.
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 4),
        title: Text(
          L10N.of(context).elaborationErrorDetailsLabel,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SelectableText(
              detail,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: kCruxMonoFontFamily,
                fontFamilyFallback: kCruxMonoFontFamilyFallback,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
