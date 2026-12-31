// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

/// One annotation the user deleted: its [id], and a [sequence] number so two
/// deletions of the same id are two events.
@immutable
class AnnotationDeletion {
  /// A deletion of [id].
  const AnnotationDeletion(this.id, this.sequence);

  /// The deleted annotation's id.
  final String id;

  /// Counts the deletions of this tab.
  final int sequence;

  @override
  bool operator ==(Object other) =>
      other is AnnotationDeletion &&
      other.id == id &&
      other.sequence == sequence;

  @override
  int get hashCode => Object.hash(id, sequence);
}

/// The last annotation the user deleted in this tab, or null before any.
///
/// `InSessionAnnotationStore.removeAnnotation` records it; the notes folder
/// beside the design (netcrux#112) listens and deletes that note's file.
/// Replacing the tab's annotations (a session opened, `clear`) records
/// nothing, so only a user's delete ever removes a note file.
///
/// Per tab: re-bound in `netcruxTabOverridesFactory`.
final annotationDeletionsProvider =
    NotifierProvider<AnnotationDeletions, AnnotationDeletion?>(
      AnnotationDeletions.new,
      name: 'annotationDeletionsProvider',
    );

/// Notifier behind [annotationDeletionsProvider].
class AnnotationDeletions extends Notifier<AnnotationDeletion?> {
  var _sequence = 0;

  @override
  AnnotationDeletion? build() => null;

  /// Records that the user deleted annotation [id].
  void record(String id) => state = AnnotationDeletion(id, ++_sequence);
}
