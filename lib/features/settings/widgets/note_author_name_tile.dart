// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_ide_layout/crux_ide_layout.dart' show CruxTextField;
import 'package:crux_material/crux_material.dart';
import 'package:crux_settings_ui/crux_settings_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// Settings, General: **Your name on notes**, the name new review notes and
/// replies are signed with (`AppSettings.noteAuthorName`). Empty leaves them
/// unsigned; the operating system's user name is never used.
class NoteAuthorNameTile extends ConsumerStatefulWidget {
  /// The tile, showing [initialName].
  const NoteAuthorNameTile({required this.initialName, super.key});

  /// Widget key of the field, for tests.
  static const Key fieldKey = Key('settingsNoteAuthorNameField');

  /// The stored name at build time.
  final String initialName;

  @override
  ConsumerState<NoteAuthorNameTile> createState() => _NoteAuthorNameTileState();
}

class _NoteAuthorNameTileState extends ConsumerState<NoteAuthorNameTile> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10N.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: CruxFormRow(
        label: l10n.settingsNoteAuthorNameLabel,
        help: l10n.settingsNoteAuthorNameHelp,
        child: CruxTextField(
          key: NoteAuthorNameTile.fieldKey,
          controller: _controller,
          onChanged: (value) {
            unawaited(
              ref.read(appSettingsProvider.notifier).setNoteAuthorName(value),
            );
          },
        ),
      ),
    );
  }
}
