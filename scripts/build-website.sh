#!/usr/bin/env bash
# Assembles the static website into build/site:
#   website/*            → the page, styles and script (website/README.md is left out)
#   docs/icon.png        → assets/icon.png
#   docs/screenshots/*.png → screenshots/
# and fills in {{VERSION}} from MARKETING_VERSION in project.yml.
#
#   scripts/build-website.sh           # build only
#   scripts/build-website.sh --serve   # build, then preview at http://localhost:8000
#
# Runs on macOS and on the Linux GitHub Actions runner (.github/workflows/pages.yml),
# so it sticks to portable shell (no macOS-only tools, no `sed -i`).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/site"

VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' "$ROOT/project.yml" | head -n 1)"
[[ -n "$VERSION" ]] || { echo "error: MARKETING_VERSION not found in project.yml" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT/assets" "$OUT/screenshots"

for file in "$ROOT"/website/*; do
  name="$(basename "$file")"
  [[ "$name" == "README.md" ]] && continue
  cp -R "$file" "$OUT/$name"
done

# The tmp file lives inside build/site so this works identically with BSD and GNU sed.
for page in "$OUT"/*.html; do
  sed "s/{{VERSION}}/$VERSION/g" "$page" > "$page.tmp" && mv "$page.tmp" "$page"
done

cp "$ROOT/docs/icon.png" "$OUT/assets/icon.png"
shopt -s nullglob
shots=("$ROOT"/docs/screenshots/*.png)
(( ${#shots[@]} )) && cp "${shots[@]}" "$OUT/screenshots/"

expected=(home analyzer storage-map new-files duplicates junk)
missing=()
for shot in "${expected[@]}"; do
  [[ -f "$OUT/screenshots/$shot.png" ]] || missing+=("$shot.png")
done
echo "==> Website built in $OUT (version $VERSION)"
(( ${#missing[@]} )) && echo "    Missing screenshots (placeholders shown): ${missing[*]}"

if [[ "${1:-}" == "--serve" ]]; then
  echo "==> Preview: http://localhost:8000  (Ctrl-C to stop)"
  cd "$OUT" && exec python3 -m http.server 8000 --bind 127.0.0.1
fi
