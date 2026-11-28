# Shared environment for DiskScout scripts. Source it; don't run it.
# shellcheck shell=bash

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROOT

# Use full Xcode even if xcode-select still points at the Command Line Tools.
if [[ -z "${DEVELOPER_DIR:-}" ]] && [[ "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]] \
   && [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

# Local code-signing identity (created by scripts/setup-signing.sh).
SIGN_IDENTITY="DiskScout Local Signing"
SIGN_DIR="${DISKSCOUT_SIGN_DIR:-$HOME/.config/diskscout-signing}"
SIGN_KEYCHAIN="$SIGN_DIR/DiskScout-Signing.keychain-db"
SIGN_PASSWORD_FILE="$SIGN_DIR/keychain-password"
export SIGN_IDENTITY SIGN_DIR SIGN_KEYCHAIN SIGN_PASSWORD_FILE

die() { echo "error: $*" >&2; exit 1; }
info() { echo "==> $*"; }

require_xcode_license() {
  [[ -d "${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null)}/../Applications" ]] || return 0  # CLT only: no license gate
  if ! xcodebuild -license check </dev/null >/dev/null 2>&1; then
    die "Xcode's license hasn't been accepted yet. Run these once in Terminal:
  sudo xcodebuild -license accept
  xcodebuild -runFirstLaunch"
  fi
}

require_xcode() {
  require_xcode_license
  local out
  if ! out="$(xcodebuild -version 2>&1)"; then
    if [[ "$out" == *"license"* ]]; then
      die "Xcode's license hasn't been accepted. Run: sudo xcodebuild -license accept"
    fi
    die "xcodebuild isn't usable. Install Xcode from the App Store, then run:
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  sudo xcodebuild -license accept
  xcodebuild -runFirstLaunch
Details: $out"
  fi
  if [[ "$out" == *"license"* ]]; then
    die "Xcode's license hasn't been accepted. Run: sudo xcodebuild -license accept"
  fi
  command -v xcodegen >/dev/null || die "XcodeGen is missing. Install it with: brew install xcodegen"
}
