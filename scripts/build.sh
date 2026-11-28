#!/usr/bin/env bash
# Builds DiskScout.app into ./build and signs it.
#   scripts/build.sh            # Debug
#   CONFIG=Release scripts/build.sh
set -euo pipefail
source "$(dirname "$0")/env.sh"
require_xcode

CONFIG="${CONFIG:-Debug}"
cd "$ROOT"

info "Generating Xcode project"
xcodegen generate --quiet

info "Building ($CONFIG)"
xcodebuild \
  -project DiskScout.xcodeproj \
  -scheme DiskScout \
  -configuration "$CONFIG" \
  -derivedDataPath build/DerivedData \
  -destination 'platform=macOS,arch=arm64' \
  -quiet \
  build

PRODUCT="build/DerivedData/Build/Products/$CONFIG/DiskScout.app"
[[ -d "$PRODUCT" ]] || die "Build product not found at $PRODUCT"

APP="build/DiskScout.app"
rm -rf "$APP"
ditto "$PRODUCT" "$APP"

# Sign with the stable local identity if it exists; otherwise ad-hoc.
if [[ -f "$SIGN_KEYCHAIN" && -f "$SIGN_PASSWORD_FILE" ]]; then
  security unlock-keychain -p "$(cat "$SIGN_PASSWORD_FILE")" "$SIGN_KEYCHAIN"
  info "Signing with \"$SIGN_IDENTITY\""
  codesign --force --sign "$SIGN_IDENTITY" --keychain "$SIGN_KEYCHAIN" --timestamp=none "$APP"
else
  echo "warning: no local signing identity — signing ad-hoc. Full Disk Access will reset on every build."
  echo "         Run scripts/setup-signing.sh once to fix that."
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

info "Built $ROOT/$APP"
