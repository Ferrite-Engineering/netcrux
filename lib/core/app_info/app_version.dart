// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The app's version: `pubspec.yaml`'s version without its build number.
///
/// The About and update providers compare it with what the platform reports
/// (`resolveRunningVersion`). It restates `kNetCruxCliVersion` because `core/`
/// may not import `headless/` (ARCHITECTURE.md §6.2);
/// `test/core/app_info/app_version_test.dart` fails when it and the pubspec
/// disagree.
const String kNetCruxAppVersion = '2.0.0-beta.1';
