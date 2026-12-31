// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_reply.dart';
import 'package:netcrux/features/annotations/providers/review_notes_sync.dart';
import 'package:netcrux/features/settings/providers/app_settings_provider.dart';
import 'package:netcrux/l10n/generated/app_localizations.dart';

/// A note's thread under its Annotations panel row (netcrux#112): the reply
/// count, which shows or hides the replies; each reply with its author and
/// time; a reply field (Enter adds the reply, signed with the name set in
/// Settings, General); and Resolve or Reopen. Nothing is drawn for a note
/// with no replies until its thread is opened (the row's Reply, or a
/// callout's), so an unanswered note's row is as it was.
///
/// [readOnly] when the note's file in the notes folder does not read: the
/// thread is shown but cannot change, so the other side of a conflict is
/// never overwritten.
class ReviewNoteThread extends ConsumerStatefulWidget {
  /// The thread of [note].
  const ReviewNoteThread({
    required this.note,
    this.readOnly = false,
    super.key,
  });

  /// The note.
  final Annotation note;

  /// Whether replying and resolving are refused.
  final bool readOnly;

  @override
  ConsumerState<ReviewNoteThread> createState() => _ReviewNoteThreadState();
}

class _ReviewNoteThreadState extends ConsumerState<ReviewNoteThread> {
  final TextEditingController _reply = TextEditingController();
  final FocusNode _replyFocus = FocusNode(debugLabel: 'reviewNoteReply');
  bool _open = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _takeRequest(ref.read(reviewReplyFocusRequestProvider));
    });
  }

  @override
  void dispose() {
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  void _takeRequest(String? id) {
    if (id != widget.note.id) return;
    setState(() => _open = true);
    ref.read(reviewReplyFocusRequestProvider.notifier).acknowledge(id!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _replyFocus.requestFocus();
    });
  }

  ProviderContainer get _tab =>
      ProviderScope.containerOf(context, listen: false);

  void _submit() {
    final text = _reply.text.trim();
    if (text.isEmpty || widget.readOnly) return;
    final author = ref.read(appSettingsProvider).value?.noteAuthorName;
    if (addReviewNoteReply(_tab, widget.note.id, text, author: author)) {
      _reply.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10N.of(context);
    final theme = Theme.of(context);
    ref.listen<String?>(reviewReplyFocusRequestProvider, (_, next) {
      _takeRequest(next);
    });
    final note = widget.note;
    final signedAs = ref.watch(
      appSettingsProvider.select((s) => s.value?.noteAuthorName ?? ''),
    );
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // A note nobody has answered keeps its row as it was: the thread opens
    // from the row's Reply (its menu, or a callout), and Resolve is on the
    // same menu.
    if (note.replies.isEmpty && !_open) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 26, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              CruxButton(
                key: ValueKey<String>('reviewThreadToggle-${note.id}'),
                variant: CruxButtonVariant.tertiary,
                dense: true,
                onPressed: () => setState(() => _open = !_open),
                icon: _open ? Icons.expand_less : Icons.expand_more,
                label: l10n.annotationThreadReplies(note.replies.length),
              ),
              if (!widget.readOnly)
                CruxButton(
                  key: ValueKey<String>('reviewThreadResolve-${note.id}'),
                  variant: CruxButtonVariant.tertiary,
                  dense: true,
                  onPressed: () => setReviewNoteResolved(
                    _tab,
                    note.id,
                    resolved: !note.threadResolved,
                  ),
                  label: note.threadResolved
                      ? l10n.annotationThreadReopen
                      : l10n.annotationThreadResolve,
                ),
            ],
          ),
          if (_open) ...<Widget>[
            for (final reply in note.replies) _ReplyView(reply: reply),
            if (!widget.readOnly) ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: CruxTextField(
                      key: ValueKey<String>(
                        'reviewThreadReplyField-${note.id}',
                      ),
                      controller: _reply,
                      focusNode: _replyFocus,
                      placeholder: l10n.annotationThreadReplyHint,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  CruxButton(
                    key: ValueKey<String>('reviewThreadReplyButton-${note.id}'),
                    variant: CruxButtonVariant.tertiary,
                    onPressed: _submit,
                    label: l10n.annotationThreadReplyButton,
                  ),
                ],
              ),
              if (signedAs.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(l10n.annotationThreadSetName, style: muted),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ReplyView extends StatelessWidget {
  const _ReplyView({required this.reply});

  final AnnotationReply reply;

  @override
  Widget build(BuildContext context) {
    final l10n = L10N.of(context);
    final theme = Theme.of(context);
    final material = MaterialLocalizations.of(context);
    final time = DateTime.fromMillisecondsSinceEpoch(reply.createdAtMillis);
    final when =
        '${material.formatShortDate(time)} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${reply.author ?? l10n.annotationThreadUnsigned} · $when',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          MarkdownBody(
            data: reply.text,
            styleSheet: MarkdownStyleSheet.fromTheme(theme),
          ),
        ],
      ),
    );
  }
}
