#!/usr/bin/env bash
# Runs the DiskScoutCore engine tests.
set -euo pipefail
source "$(dirname "$0")/env.sh"
require_xcode_license
cd "$ROOT/Packages/DiskScoutCore"
swift test "$@"
