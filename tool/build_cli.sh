#!/usr/bin/env bash
# Copyright 2026 Ferrite Engineering LLC
# SPDX-License-Identifier: Apache-2.0

# Build the headless `netcrux` binary: `info`, `search`, `connections`,
# `render` and `mcp`.
#
# The binary reads Yosys JSON netlists itself and elaborates HDL with the
# Yosys on PATH, as the app does. `render` lays drawings out with the app's
# native layout engine, which this script copies into the bundle's lib/,
# where the binary opens it (lib/services/layout/elk_ffi_library_io.dart):
#
#   <output-dir>/bundle/bin/netcrux        (netcrux.exe on Windows)
#   <output-dir>/bundle/lib/libelk_ffi.dylib | libelk_ffi.so | elk_ffi.dll
#   <output-dir>/bundle/lib/               (and hook assets, if any)
#
# The library is the one the desktop build made (native/elk_ffi/target/
# universal-release on macOS, target/release elsewhere), or, when there is
# none, one built here with cargo. A bundle without it would answer every
# render with an engine_error, so the script stops instead.
#
# Why `dart build cli` and not `dart compile exe`: `dart compile` refuses to
# run when any package in the resolution declares a native build hook, and
# `objective_c` does, pulled in by a Flutter plugin the desktop app needs and
# this binary never touches (resolution is per package, not per entry point).
# `dart build cli` compiles the same AOT executable. WaveCrux, LintCrux and
# SimCrux build their binaries the same way.
#
# This script is also a proof that the binary's import closure is
# Flutter-free: a `package:flutter/...` import anywhere in it fails the
# compile here (`test/static/headless_cli_closure_test.dart` catches it
# sooner).
#
# Usage:
#   tool/build_cli.sh [output-dir]        # default: build/cli
set -euo pipefail

cd "$(dirname "$0")/.."

OUT_DIR="${1:-build/cli}"
BUNDLE="${OUT_DIR}/bundle"

case "$(uname -s)" in
  Darwin) EXE="netcrux"; ELK="libelk_ffi.dylib" ;;
  Linux) EXE="netcrux"; ELK="libelk_ffi.so" ;;
  MINGW*|MSYS*|CYGWIN*) EXE="netcrux.exe"; ELK="elk_ffi.dll" ;;
  *) echo "error: no build for $(uname -s)" >&2; exit 1 ;;
esac

echo "==> dart build cli -t bin/netcrux.dart -o ${OUT_DIR}"
dart build cli -t bin/netcrux.dart -o "${OUT_DIR}"

BIN="${BUNDLE}/bin/${EXE}"
if [[ ! -x "${BIN}" ]]; then
  echo "error: expected executable at ${BIN}" >&2
  exit 1
fi

echo "==> layout engine library (${ELK})"
ELK_LIB=""
for candidate in \
  "native/elk_ffi/target/universal-release/${ELK}" \
  "native/elk_ffi/target/release/${ELK}"; do
  if [[ -f "${candidate}" ]]; then
    ELK_LIB="${candidate}"
    break
  fi
done
if [[ -z "${ELK_LIB}" ]]; then
  if ! command -v cargo > /dev/null; then
    echo "error: no ${ELK} built and no cargo to build it (render needs it)" >&2
    exit 1
  fi
  cargo build --release --manifest-path native/elk_ffi/Cargo.toml
  ELK_LIB="native/elk_ffi/target/release/${ELK}"
fi
mkdir -p "${BUNDLE}/lib"
cp "${ELK_LIB}" "${BUNDLE}/lib/${ELK}"
echo "    ${ELK_LIB} -> ${BUNDLE}/lib/${ELK}"

echo "==> smoke test"
"${BIN}" --version
"${BIN}" --help > /dev/null
# Reads the fixture netlist on the parse worker, so the isolate code runs.
"${BIN}" info spec/fixtures/counter.json --json > /dev/null
# Opens the layout engine from lib/, from another directory, so the
# development build under native/ cannot stand in for it.
SMOKE_DIR="$(mktemp -d)"
FIXTURE="$(pwd)/spec/fixtures/counter.json"
BIN_ABS="$(cd "$(dirname "${BIN}")" && pwd)/${EXE}"
(cd "${SMOKE_DIR}" && "${BIN_ABS}" render "${FIXTURE}" --svg smoke.svg --json > /dev/null)
test -s "${SMOKE_DIR}/smoke.svg"
rm -rf "${SMOKE_DIR}"

echo "==> built ${BIN}"
