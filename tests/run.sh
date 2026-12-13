#!/bin/sh
# Runs the service against a stubbed Noctalia host. The plain luau CLI has no
# file API and isolates modules, so the pieces are bundled into one script.
set -e
cd "$(dirname "$0")/.."
bundle=$(mktemp)
trap 'rm -f "$bundle"' EXIT
{
  cat tests/host_stub.luau
  echo 'local __lib = (function()'
  cat trains/lib/trains.luau
  echo 'end)()'
  echo 'local function require() return __lib end'
  cat trains/service.luau tests/trains_test.luau
} > "$bundle"
"${LUAU:-luau}" "$bundle"
