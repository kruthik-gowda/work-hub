#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Work Hub.app"
OUTPUT="${WORKHUB_DMG_OUTPUT:-$ROOT/dist/Work Hub 0.5.0.dmg}"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/workhub-dmg.XXXXXX")"

cleanup() {
    rm -rf "$STAGING"
}
trap cleanup EXIT

if [[ ! -d "$APP" ]]; then
    printf 'Error: app bundle not found: %s\n' "$APP" >&2
    printf '%s\n' 'Run scripts/package-app.sh first.' >&2
    exit 2
fi

codesign --verify --strict --deep "$APP"
ditto "$APP" "$STAGING/Work Hub.app"
ln -s /Applications "$STAGING/Applications"
cat > "$STAGING/Install Read Me.txt" <<'EOF'
Work Hub 0.5.0

See the included Install Work Hub.md for installation and Gatekeeper guidance.
EOF
cp "$ROOT/INSTALL.md" "$STAGING/Install Work Hub.md"
if [[ -f "$ROOT/dist/APPROVAL-INFO.txt" ]]; then
    cp "$ROOT/dist/APPROVAL-INFO.txt" "$STAGING/Administrator Approval Info.txt"
fi

mkdir -p "$(dirname "$OUTPUT")"
rm -f "$OUTPUT"
hdiutil create \
    -volname "Work Hub 0.5.0" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    "$OUTPUT"
hdiutil verify "$OUTPUT"
printf 'Built installer disk image: %s\n' "$OUTPUT"
