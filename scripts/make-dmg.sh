#!/usr/bin/env bash
# Builds a Release DiskScout.app and packages it as dist/DiskScout-<version>.dmg
# (plus a .sha256 checksum) for distribution outside the App Store, and a
# fixed-name copy, dist/DiskScout.dmg, to upload to GitHub Releases.
#
#   scripts/make-dmg.sh
#
# The app is signed with the local identity from scripts/setup-signing.sh when
# present (keep using the SAME identity for every release, so users' Full Disk
# Access grant survives updates), otherwise ad-hoc. It is not notarized; the
# README and the "READ ME FIRST" file in the image explain "Open Anyway".
set -euo pipefail
source "$(dirname "$0")/env.sh"
require_xcode
cd "$ROOT"

CONFIG=Release "$ROOT/scripts/build.sh"
APP="build/DiskScout.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"

# Release builds must not contain the Debug-only launch hooks.
if strings "$APP/Contents/MacOS/DiskScout" | grep -q "DISKSCOUT_OPEN"; then
  die "Release binary contains Debug launch hooks — check #if DEBUG blocks."
fi
[[ -f "$APP/Contents/Resources/AppIcon.icns" || -f "$APP/Contents/Resources/Assets.car" ]] \
  || echo "warning: no app icon found in the bundle"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/DiskScout.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/READ ME FIRST.txt" <<EOF
DiskScout $VERSION

1. Drag DiskScout to the Applications folder.
2. Open it. macOS will say it "cannot verify" the app, because DiskScout is
   free and not notarized by Apple. Click Done (not Move to Trash).
3. Open System Settings → Privacy & Security, scroll down, and click
   "Open Anyway" next to the DiskScout message. Confirm with your password.
   (Alternative, in Terminal:  xattr -dr com.apple.quarantine /Applications/DiskScout.app)
4. DiskScout then asks for Full Disk Access so it can see all your files.
   It only reads file names, sizes and dates, and never uploads anything.

Source code, documentation and license: see the project's README.
EOF

mkdir -p dist
DMG="dist/DiskScout-$VERSION.dmg"
rm -f "$DMG" "$DMG.sha256"
info "Creating $DMG"
hdiutil create -quiet -volname "DiskScout $VERSION" -srcfolder "$STAGE" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"

if [[ -f "$SIGN_KEYCHAIN" && -f "$SIGN_PASSWORD_FILE" ]]; then
  security unlock-keychain -p "$(cat "$SIGN_PASSWORD_FILE")" "$SIGN_KEYCHAIN"
  codesign --force --sign "$SIGN_IDENTITY" --keychain "$SIGN_KEYCHAIN" --timestamp=none "$DMG"
fi

(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")

# Fixed-name copy for GitHub Releases: the website's Download button links to
# releases/latest/download/DiskScout.dmg, which only works if the name never changes.
cp "$DMG" dist/DiskScout.dmg
(cd dist && shasum -a 256 DiskScout.dmg > DiskScout.dmg.sha256)

info "Done: $ROOT/$DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '), version $VERSION build $BUILD)"
cat "$DMG.sha256"
info "Upload to the GitHub release: dist/DiskScout.dmg and dist/DiskScout.dmg.sha256"
