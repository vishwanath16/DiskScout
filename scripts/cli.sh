#!/usr/bin/env bash
# Builds (release) and runs the engine's command-line tool. Read-only.
#   scripts/cli.sh scan ~ --du
#   scripts/cli.sh scan / --top 20
#   scripts/cli.sh --help
set -euo pipefail
source "$(dirname "$0")/env.sh"
require_xcode_license
# Don't cd: relative paths in the arguments should resolve from where you ran this.
PKG="$ROOT/Packages/DiskScoutCore"
swift build -c release --package-path "$PKG" --product diskscout-cli 2>&1 | grep -E "error|warning: " >&2 || true
exec "$PKG/.build/release/diskscout-cli" "$@"
