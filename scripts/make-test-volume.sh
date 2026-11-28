#!/usr/bin/env bash
# Creates and mounts a disposable disk image "DSTest" full of duplicates, an
# APFS clone, a hard link, big files and fresh "downloads", for safely trying
# DiskScout's Trash / Empty Trash / Duplicates features without touching real
# data. Remove it with:  hdiutil detach /Volumes/DSTest && rm ~/Downloads/DSTest.dmg
#
# In DiskScout: Settings → "Show mounted disk images", then pick DSTest.
set -euo pipefail

NAME="${1:-DSTest}"
IMAGE="$HOME/Downloads/$NAME.dmg"
VOL="/Volumes/$NAME"

if [[ -d "$VOL" ]]; then
  echo "error: $VOL is already mounted. Detach it first: hdiutil detach \"$VOL\"" >&2
  exit 1
fi
rm -f "$IMAGE"
hdiutil create -quiet -size 300m -fs APFS -volname "$NAME" "$IMAGE"
hdiutil attach -quiet "$IMAGE"

mkdir -p "$VOL/Photos/2025" "$VOL/Backup/Old Phone" "$VOL/Desktop copy" "$VOL/Downloads"

# Four "photos" (random data), each also present in an old backup.
for i in 1 2 3 4; do
  head -c $((150000 + i * 20000)) /dev/urandom > "$VOL/Photos/2025/IMG_000$i.jpg"
  cp "$VOL/Photos/2025/IMG_000$i.jpg" "$VOL/Backup/Old Phone/IMG_000$i.jpg"
done
touch -t 202401010000 "$VOL/Backup/Old Phone/"*.jpg            # backups are older
cp "$VOL/Photos/2025/IMG_0001.jpg" "$VOL/Desktop copy/IMG_0001 (1).jpg"
cp -c "$VOL/Photos/2025/IMG_0002.jpg" "$VOL/Desktop copy/IMG_0002 clone.jpg"   # APFS clone

# A 30 MB "video" with a real copy and a hard link (the link is not a duplicate).
head -c 31457280 /dev/urandom > "$VOL/Downloads/video.mov"
cp "$VOL/Downloads/video.mov" "$VOL/Backup/video.mov"
ln "$VOL/Downloads/video.mov" "$VOL/Downloads/video-hardlink.mov"

# Unique large files for Large Files / Trash testing.
head -c 52428800 /dev/urandom > "$VOL/Downloads/big-download.zip"
mkfile -n 40m "$VOL/Downloads/installer.dmg"

echo "Mounted $VOL ($(find "$VOL" -type f -not -path '*/.*' | wc -l | tr -d ' ') files). Image: $IMAGE"
