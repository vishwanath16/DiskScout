#!/usr/bin/env bash
# Creates and mounts "Media Drive", a 16 GB demo disk image full of realistic fake
# files (about 7 GB on disk), for screenshots that don't show anyone's real files.
#
#   scripts/make-demo-volume.sh [image-path]      # default: ~/Downloads/DiskScout-Demo.sparseimage
#
# Then, in a Debug build, point New Files and Junk at the demo home folder:
#   open --env DISKSCOUT_DEMO_HOME="/Volumes/Media Drive/Users/alex" build/DiskScout.app
# (and turn on Settings → Show mounted disk images to see the drive).
#
# Clean up:  hdiutil detach "/Volumes/Media Drive" && rm ~/Downloads/DiskScout-Demo.sparseimage
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${1:-$HOME/Downloads/DiskScout-Demo.sparseimage}"
NAME="Media Drive"

if [[ -d "/Volumes/$NAME" ]]; then
  echo "error: /Volumes/$NAME is already mounted. Detach it first: hdiutil detach \"/Volumes/$NAME\"" >&2
  exit 1
fi
rm -f "$IMAGE"
echo "==> Creating $IMAGE"
hdiutil create -quiet -size 16g -type SPARSE -fs APFS -volname "$NAME" "$IMAGE"
hdiutil attach -quiet "$IMAGE"
swift "$ROOT/scripts/demo-content.swift" "/Volumes/$NAME"
df -h "/Volumes/$NAME" | tail -1
