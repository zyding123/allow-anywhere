#!/bin/bash
#
# Self-contained verification: build if needed, run pure unit tests,
# read-only diagnostics, and the close-button path test (window close must
# terminate the whole process; nothing is left in the Dock or background).
# Never changes the real Gatekeeper state and never opens System Settings.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/AllowAnywhere.app"
BIN="$APP/Contents/MacOS/AllowAnywhere"

if [ ! -x "$BIN" ]; then
  "$ROOT/scripts/build.sh"
fi

echo "==> Unit tests (no system changes)"
"$BIN" --self-test

echo
echo "==> Read-only diagnostics"
"$BIN" --diagnose

echo
echo "==> Window-close path: closing the last window terminates the process (off-screen, ~1s)"
set +e
out="$("$BIN" --close-test 2>&1)"
code=$?
set -e
summary="$(printf '%s\n' "$out" | grep 'after the window close action' || true)"
if [ "$code" -eq 0 ] && [ -n "$summary" ]; then
  echo "PASS  --close-test exit=0 | $summary"
else
  echo "FAIL  --close-test exit=$code"
  printf '%s\n' "$out" | tail -20
  exit 1
fi
