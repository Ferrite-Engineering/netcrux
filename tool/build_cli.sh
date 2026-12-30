#!/usr/bin/env bash
# Copyright 2026 Ferrite Engineering LLC
# SPDX-License-Identifier: Apache-2.0

# Build the headless `netcrux` binary: `info`, `search`, `connections`,
# `render` and `mcp`.
#
# The binary reads Yosys JSON netlists itself and elaborates HDL with the
# Yosys on PATH, as the app does. `render` lays drawings out with the app's
# native layout engine, which goes into the bundle's lib/, where the binary
# opens it (lib/services/layout/elk_ffi_library_io.dart):
#
#   <output-dir>/bundle/bin/netcrux        (netcrux.exe on Windows)
#   <output-dir>/bundle/lib/libelk_ffi.dylib | libelk_ffi.so | elk_ffi.dll
#   <output-dir>/bundle/lib/               (and hook assets, if any)
#
# The library is the one the desktop build made (native/elk_ffi/target/
# universal-release on macOS, target/release elsewhere), or, when there is
# none, one built here with cargo. A bundle without it would answer every
# render with an engine_error, so the build stops instead.
#
# The build itself is crux-shared/tool/build-cli.sh, the suite's one CLI
# build (`dart build cli`, the library copied into the bundle, the binary run
# with --version and --help); its header says why `dart build cli` and not
# `dart compile exe`. That compile is also a proof that the binary's import
# closure is Flutter-free (`test/static/headless_cli_closure_test.dart`
# catches it sooner). Here: the entry point, the library, a smoke command
# that reads the fixture netlist on the parse worker, and a render from
# another directory, so the development build under native/ cannot stand in
# for the bundled library.
#
# Usage:
#   tool/build_cli.sh [output-dir]        # default: build/cli
set -euo pipefail

cd "$(dirname "$0")/.."

OUT_DIR="${1:-build/cli}"

crux-shared/tool/build-cli.sh \
  --native-crate native/elk_ffi --native-name elk_ffi \
  --native-from universal-release --native-from release \
  --smoke "info spec/fixtures/counter.json --json" \
  . bin/netcrux.dart "${OUT_DIR}"

BIN="${OUT_DIR}/bundle/bin/netcrux"
[[ -f "${BIN}.exe" ]] && BIN="${BIN}.exe"

echo "==> render from another directory"
SMOKE_DIR="$(mktemp -d)"
FIXTURE="$(pwd)/spec/fixtures/counter.json"
BIN_ABS="$(cd "$(dirname "${BIN}")" && pwd)/$(basename "${BIN}")"
(cd "${SMOKE_DIR}" && "${BIN_ABS}" render "${FIXTURE}" --svg smoke.svg --json > /dev/null)
test -s "${SMOKE_DIR}/smoke.svg"
rm -rf "${SMOKE_DIR}"

echo "==> built ${BIN}"
