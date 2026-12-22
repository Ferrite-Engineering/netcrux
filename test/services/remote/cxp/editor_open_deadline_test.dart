// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netcrux/services/remote/cxp/editor_open_service.dart';

/// A CXP peer's `request_open_source` is answered once the editor command
/// returns. An editor that waits for its file to close (`code --wait`,
/// `subl -w`, `gvim -f`) never returns while it is open, so without a
/// deadline the peer never got its acknowledgement and the handler held the
/// request forever.
void main() {
  test('an editor still running at the deadline is reported as launched, '
      'and the answer comes at the deadline', () async {
    final never = Completer<ProcessResult>();
    final service = EditorOpenService(
      processRunner: (executable, arguments) => never.future,
      launchDeadline: const Duration(milliseconds: 20),
    );
    final result = await service
        .openSourceLocation(
          commandTemplate: 'code --wait -g {file}:{line}',
          filePath: Platform.isWindows ? r'C:\src\top.v' : '/src/top.v',
          line: 3,
        )
        .timeout(const Duration(seconds: 5));
    expect(result.honored, isTrue);
  });

  test('the default deadline is bounded', () {
    expect(kEditorLaunchDeadline, greaterThan(Duration.zero));
    expect(
      kEditorLaunchDeadline,
      lessThanOrEqualTo(const Duration(seconds: 30)),
    );
  });
}
