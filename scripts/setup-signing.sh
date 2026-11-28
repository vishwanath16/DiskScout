#!/usr/bin/env bash
# Creates a self-signed code-signing identity in a dedicated keychain.
#
# Why: ad-hoc signatures change on every build, so macOS forgets the Full Disk
# Access grant each time. A stable certificate gives the app a stable identity
# ("designated requirement"), so the grant survives rebuilds and updates.
#
# - Free, no Apple account needed, no GUI prompts.
# - Your login keychain is not touched; a separate keychain is created in
#   ~/.config/diskscout-signing/.
# - BACK UP that folder. Releases must be signed with the same certificate,
#   or users' Full Disk Access grants reset on update.
# - Never commit it: it contains the private key.
set -euo pipefail
source "$(dirname "$0")/env.sh"

if [[ -f "$SIGN_KEYCHAIN" && -f "$SIGN_PASSWORD_FILE" ]]; then
  security unlock-keychain -p "$(cat "$SIGN_PASSWORD_FILE")" "$SIGN_KEYCHAIN"
  if security find-identity -p codesigning "$SIGN_KEYCHAIN" | grep -q "\"$SIGN_IDENTITY\""; then
    info "Signing identity \"$SIGN_IDENTITY\" already exists in $SIGN_KEYCHAIN"
    exit 0
  fi
fi

command -v openssl >/dev/null || die "openssl not found"

mkdir -p "$SIGN_DIR"
chmod 700 "$SIGN_DIR"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PASSWORD="$(openssl rand -hex 24)"
printf '%s' "$PASSWORD" > "$SIGN_PASSWORD_FILE"
chmod 600 "$SIGN_PASSWORD_FILE"

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = v3
[dn]
CN = $SIGN_IDENTITY
[v3]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

info "Generating certificate (valid 20 years)"
openssl req -x509 -newkey rsa:3072 -nodes -days 7300 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null

# macOS `security` can only import PKCS#12 files using the legacy algorithms.
P12_FLAGS=()
if openssl version | grep -qE '^OpenSSL [3-9]'; then
  P12_FLAGS=(-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1)
fi
openssl pkcs12 -export "${P12_FLAGS[@]}" -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$SIGN_IDENTITY" -out "$SIGN_DIR/DiskScout-Signing.p12" -passout "pass:$PASSWORD"
chmod 600 "$SIGN_DIR/DiskScout-Signing.p12"

info "Creating keychain $SIGN_KEYCHAIN"
rm -f "$SIGN_KEYCHAIN"
security create-keychain -p "$PASSWORD" "$SIGN_KEYCHAIN"
security set-keychain-settings "$SIGN_KEYCHAIN"   # no auto-lock timeout
security unlock-keychain -p "$PASSWORD" "$SIGN_KEYCHAIN"
security import "$SIGN_DIR/DiskScout-Signing.p12" -k "$SIGN_KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$SIGN_KEYCHAIN" >/dev/null

security find-identity -p codesigning "$SIGN_KEYCHAIN" | grep -q "\"$SIGN_IDENTITY\"" \
  || die "Identity import failed"

info "Done. Signing identity \"$SIGN_IDENTITY\" is ready."
echo "    It shows as 'not trusted' in security find-identity — that's expected and fine for local signing."
echo "    Back up $SIGN_DIR (it holds the private key + keychain password)."
