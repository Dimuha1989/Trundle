#!/bin/zsh
# Builds and runs the tests in Tests/Checks against the app's sources.
# The Command Line Tools ship neither XCTest nor the Swift Testing macro
# plugin, so the tests are compiled with swiftc into one small executable.
# Usage: scripts/test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="$ROOT/.build/checks"
mkdir -p "$OUT"
rm -f "${OUT:?}/checks"   # never run a stale build if compiling fails

# Everything except the @main entry point, which would clash with main.swift.
SOURCES=("${(@f)$(find Sources/Trundle -name '*.swift' ! -path '*/App/*' | sort)}")
TESTS=("${(@f)$(find Tests/Checks -name '*.swift' | sort)}")

swiftc -Onone -enable-testing -o "$OUT/checks" "${SOURCES[@]}" "${TESTS[@]}" 2>&1 \
    | grep -v "search path" || true
[[ -x "$OUT/checks" ]] || { echo "Build failed"; exit 1; }

FIXTURES_DIR="$ROOT/Tests/Fixtures" "$OUT/checks"
