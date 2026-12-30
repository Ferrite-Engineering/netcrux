// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:netcrux/domain/models/overlay/net_overlay.dart';
import 'package:netcrux/services/overlay/net_overlay_resolver.dart';

/// The largest overlay file read: a report of a few hundred thousand items.
/// A larger file is refused rather than read into memory.
const int kNetOverlayMaxBytes = 64 * 1024 * 1024;

/// Why an overlay file could not be loaded: it could not be read, or it is
/// not an overlay file. [line] is the line of the problem when the file was
/// read.
class NetOverlayLoadException implements Exception {
  /// The exception.
  const NetOverlayLoadException(this.message, {this.line});

  /// What is wrong, naming the line when there is one, never the path.
  final String message;

  /// The line, from 1, when the file was read.
  final int? line;

  @override
  String toString() => message;
}

/// Reads and parses the overlay file at [path].
///
/// Throws [NetOverlayLoadException]: the file is missing, is not a file,
/// cannot be read, is larger than [kNetOverlayMaxBytes], or does not follow
/// the format (its message then names the line).
Future<NetOverlaySource> readNetOverlayFile(String path) async {
  final file = File(path);
  final String text;
  try {
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
      throw const NetOverlayLoadException('the overlay is not a file here');
    }
    if (await file.length() > kNetOverlayMaxBytes) {
      throw const NetOverlayLoadException(
        'the overlay is larger than ${kNetOverlayMaxBytes ~/ (1024 * 1024)} '
        'MB',
      );
    }
    text = await file.readAsString();
  } on FileSystemException catch (e) {
    throw NetOverlayLoadException(
      'the overlay could not be read: ${e.osError?.message ?? e.message}',
    );
  } on FormatException {
    throw const NetOverlayLoadException('the overlay is not UTF-8 text');
  }
  try {
    return NetOverlaySource(path: path, document: parseNetOverlay(text));
  } on NetOverlayFormatException catch (e) {
    throw NetOverlayLoadException(e.toString(), line: e.line);
  } on FormatException {
    // A backstop: the reader turns every malformed input it knows into a
    // NetOverlayFormatException, so this is an input it missed.
    throw const NetOverlayLoadException(
      'the overlay does not follow the format',
    );
  }
}
