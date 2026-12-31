// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';

/// One reply in an annotation's thread: who wrote it, when, and its Markdown
/// [text]. Replies are appended and never edited.
///
/// Pure data: no Flutter imports.
@immutable
class AnnotationReply {
  /// Creates a reply.
  const AnnotationReply({
    required this.createdAtMillis,
    required this.text,
    this.author,
  });

  /// Reads a reply from the session shape [toJson] writes, or `null` when it
  /// is malformed (no time, or empty text).
  static AnnotationReply? fromJson(Object? json) {
    if (json is! Map) return null;
    final time = json['createdAtMillis'];
    final text = json['text'];
    final author = json['author'];
    if (time is! int || text is! String || text.trim().isEmpty) return null;
    return AnnotationReply(
      createdAtMillis: time,
      text: text,
      author: author is String && author.isNotEmpty ? author : null,
    );
  }

  /// The name the reply was signed with, or `null` when unsigned.
  final String? author;

  /// When it was written (milliseconds since epoch).
  final int createdAtMillis;

  /// Markdown source, never empty.
  final String text;

  /// The session shape: `author` (omitted when unsigned), `createdAtMillis`
  /// and `text`.
  Map<String, Object?> toJson() => <String, Object?>{
    if (author != null) 'author': author,
    'createdAtMillis': createdAtMillis,
    'text': text,
  };

  @override
  bool operator ==(Object other) =>
      other is AnnotationReply &&
      other.author == author &&
      other.createdAtMillis == createdAtMillis &&
      other.text == text;

  @override
  int get hashCode => Object.hash(author, createdAtMillis, text);

  @override
  String toString() => 'AnnotationReply($author, $createdAtMillis)';
}
