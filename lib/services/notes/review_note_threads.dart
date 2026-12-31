// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:netcrux/domain/models/annotation.dart';
import 'package:netcrux/domain/models/annotation_target.dart';

/// The number of open review threads (notes not resolved) on elements of
/// each module, by module name, for the Hierarchy's counts. A note on a
/// whole scope counts for no module (its scope path names an instance, not
/// a module), and a note written before modules were recorded has none.
Map<String, int> openReviewNotesByModule(Iterable<Annotation> notes) {
  final counts = <String, int>{};
  for (final note in notes) {
    if (!note.isOpenThread) continue;
    if (note.targetKind == AnnotationTargetKind.scope) continue;
    final module = note.moduleName;
    if (module == null) continue;
    counts[module] = (counts[module] ?? 0) + 1;
  }
  return counts;
}
