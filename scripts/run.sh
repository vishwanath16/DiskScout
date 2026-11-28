#!/usr/bin/env bash
# Builds, then (re)launches DiskScout.
set -euo pipefail
source "$(dirname "$0")/env.sh"
"$ROOT/scripts/build.sh"
pkill -x DiskScout 2>/dev/null && sleep 0.5 || true
open "$ROOT/build/DiskScout.app"
