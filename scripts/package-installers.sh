#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP="dist/Work Hub.app"
ZIP="dist/Work Hub 0.5.0.zip"
DMG="dist/Work Hub 0.5.0.dmg"
CHECKSUMS="dist/SHA256SUMS"
APPROVAL_INFO="dist/APPROVAL-INFO.txt"

"$ROOT/scripts/package-app.sh"
codesign --verify --strict --deep "$APP"
plutil -lint "$APP/Contents/Info.plist"

{
    cat <<'EOF'
Work Hub local development build approval details

This app is signed with a local self-signed development certificate. These
identifiers help an administrator evaluate a narrowly scoped MDM allowlist.
They do not make the app Developer ID signed or notarized. Do not disable
Gatekeeper or remove quarantine to launch this build.

EOF
    codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => /Designated requirement: /p'
    codesign -dv --verbose=4 "$APP" 2>&1 | awk -F= '/^(Identifier|CDHash|Authority|TeamIdentifier)=/ { print }'
} > "$APPROVAL_INFO"

rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
"$ROOT/scripts/package-dmg.sh"
hdiutil verify "$DMG"

shasum -a 256 \
    "$APP/Contents/MacOS/WorkHub" \
    "$APP/Contents/Resources/AppIcon.icns" \
    "$ZIP" \
    "$DMG" \
    "$APPROVAL_INFO" > "$CHECKSUMS"

printf 'Install artifacts and checksums are in %s/dist\n' "$ROOT"
cat "$CHECKSUMS"
