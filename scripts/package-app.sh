#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# Calendar and other macOS privacy grants are tracked against the app's code
# identity. An ad-hoc signature's default designated requirement is tied to
# the executable hash, so rebuilding can make macOS treat the app as new and
# prompt again. Fail closed instead of silently packaging such a build.
SIGNING_IDENTITY="${WORKHUB_SIGNING_IDENTITY:-}"
if [[ -z "$SIGNING_IDENTITY" ]]; then
    SIGNING_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '$2 == "Work Hub Local Development Signing" { line=$1; sub(/^[[:space:]]*[0-9]+\)[[:space:]]+/, "", line); sub(/[[:space:]]+$/, "", line); print line; exit }')"
fi
if [[ -z "$SIGNING_IDENTITY" || "$SIGNING_IDENTITY" == "-" ]]; then
    printf '%s\n' 'Error: no trusted stable Work Hub signing identity is available.' >&2
    printf '%s\n' 'Packaging is stopped to avoid an ad-hoc app identity that can re-trigger macOS privacy prompts after rebuilds.' >&2
    printf '%s\n' 'Install/trust the Work Hub Local Development Signing identity, or set WORKHUB_SIGNING_IDENTITY to a valid stable codesign identity.' >&2
    exit 2
fi

APP="${WORKHUB_APP_OUTPUT:-$ROOT/dist/Work Hub.app}"
if [[ "$APP" != /* ]]; then
    APP="$ROOT/$APP"
fi
CONTENTS="$APP/Contents"
if [[ "${WORKHUB_FIXTURE_BUILD:-0}" != "0" && "${WORKHUB_FIXTURE_BUILD:-0}" != "1" ]]; then
    printf '%s\n' 'Error: WORKHUB_FIXTURE_BUILD must be 0 or 1.' >&2
    exit 2
fi
if [[ "${WORKHUB_FIXTURE_BUILD:-0}" == "1" && ( -z "${WORKHUB_APP_OUTPUT:-}" || "$APP" == "$ROOT/dist/Work Hub.app" ) ]]; then
    printf '%s\n' 'Error: synthetic QA requires a separate explicit output bundle.' >&2
    exit 2
fi
if /bin/ps -axo comm= | /usr/bin/awk -v expected="$CONTENTS/MacOS/WorkHub" '$0 == expected { found = 1 } END { exit !found }'; then
    printf '%s\n' 'Error: quit this Work Hub app before replacing its running bundle.' >&2
    exit 2
fi
# A caller that has just built/tested a frozen release may pin that exact
# executable, avoiding a second compile. Default packaging still builds first.
if [[ -n "${WORKHUB_VERIFIED_EXECUTABLE_SHA256:-}" ]]; then
    if [[ ! -x .build/release/WorkHub || "$(shasum -a 256 .build/release/WorkHub | awk '{print $1}')" != "$WORKHUB_VERIFIED_EXECUTABLE_SHA256" ]]; then
        printf '%s\n' 'Error: the verified release executable is missing or changed; packaging stopped.' >&2
        exit 2
    fi
else
    BUILD_ALL=0 swift build -c release
fi
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
rm -f "$CONTENTS/AppIcon.icns"
cp .build/release/WorkHub "$CONTENTS/MacOS/WorkHub"
if [[ -n "${WORKHUB_VERIFIED_EXECUTABLE_SHA256:-}" && "$(shasum -a 256 "$CONTENTS/MacOS/WorkHub" | awk '{print $1}')" != "$WORKHUB_VERIFIED_EXECUTABLE_SHA256" ]]; then
    printf '%s\n' 'Error: the copied executable differs from the verified release; packaging stopped.' >&2
    exit 2
fi
cp scripts/workhub-usage-feed.py "$CONTENTS/Resources/workhub-usage-feed.py"
mkdir -p "$CONTENTS/Resources/ThirdPartyLicenses"
cp -f ThirdPartyLicenses/*.txt "$CONTENTS/Resources/ThirdPartyLicenses/"

# Reuse this signed service byte-for-byte when only the UI/core changes. Its
# sources deliberately do not depend on WorkHubCore. No credential files live
# in this cache: it holds executable code and its bundle metadata only.
SERVICE_ID="com.local.workhub.credentials"
SERVICE_HASH="$(cat Sources/WorkHubCredentialProtocol/*.swift Sources/WorkHubCredentialService/*.swift scripts/credential-service-Info.plist; printf '%s\n' "$SIGNING_IDENTITY" 'credential-service-bundle-v2'; swift --version)"
SERVICE_HASH="$(printf '%s' "$SERVICE_HASH" | shasum -a 256 | awk '{print $1}')"
SERVICE_CACHE="$ROOT/.build/credential-service-stable/$SERVICE_HASH/$SERVICE_ID.xpc"
SIGNING_ARGS=(--force --sign "$SIGNING_IDENTITY")
if [[ -n "${WORKHUB_SIGNING_KEYCHAIN:-}" ]]; then
    SIGNING_ARGS+=(--keychain "$WORKHUB_SIGNING_KEYCHAIN")
fi
if [[ ! -d "$SERVICE_CACHE" ]]; then
    mkdir -p "$SERVICE_CACHE/Contents/MacOS"
    cp .build/release/WorkHubCredentialService "$SERVICE_CACHE/Contents/MacOS/WorkHubCredentialService"
    cp scripts/credential-service-Info.plist "$SERVICE_CACHE/Contents/Info.plist"
    codesign "${SIGNING_ARGS[@]}" "$SERVICE_CACHE"
fi
codesign --verify --strict "$SERVICE_CACHE"
mkdir -p "$CONTENTS/XPCServices"
rm -rf "$CONTENTS/XPCServices/$SERVICE_ID.xpc"
ditto "$SERVICE_CACHE" "$CONTENTS/XPCServices/$SERVICE_ID.xpc"

ICONSET="$ROOT/.build/Work Hub.iconset"
mkdir -p "$ICONSET"
swift scripts/create-app-icon.swift "$ROOT/.build/Work Hub 1024.png"
for spec in "16 16" "16@2 32" "32 32" "32@2 64" "128 128" "128@2 256" "256 256" "256@2 512" "512 512" "512@2 1024"; do
    name="${spec%% *}"
    pixels="${spec##* }"
    if [[ "$name" == *"@2" ]]; then
        base="${name%@2}"
        output="icon_${base}x${base}@2x.png"
    else
        output="icon_${name}x${name}.png"
    fi
    sips --resampleHeightWidth "$pixels" "$pixels" "$ROOT/.build/Work Hub 1024.png" --out "$ICONSET/$output" >/dev/null
done
iconutil --convert icns "$ICONSET" --output "$CONTENTS/Resources/AppIcon.icns"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Work Hub</string>
    <key>CFBundleDisplayName</key><string>Work Hub</string>
    <key>CFBundleIdentifier</key><string>com.local.workhub</string>
    <key>CFBundleExecutable</key><string>WorkHub</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>0.30.12</string>
    <key>CFBundleShortVersionString</key><string>0.30.12</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Work Hub reads upcoming event times and meeting links for your daily schedule. It does not create or change Calendar events.</string>
    <key>NSMicrophoneUsageDescription</key><string>Only when you start voice input or opt into your microphone during meeting notes, Work Hub transcribes audio locally. No audio is saved or uploaded.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>Work Hub uses on-device speech transcription for voice tasks and explicitly started meeting notes. No cloud recognition fallback is used.</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

if [[ "${WORKHUB_FIXTURE_BUILD:-0}" == "1" ]]; then
    /usr/bin/plutil -replace CFBundleIdentifier -string com.local.workhub.visualqa "$CONTENTS/Info.plist"
    /usr/bin/plutil -replace CFBundleName -string 'Work Hub QA' "$CONTENTS/Info.plist"
    /usr/bin/plutil -replace CFBundleDisplayName -string 'Work Hub QA' "$CONTENTS/Info.plist"
    /usr/bin/plutil -insert WorkHubSyntheticFixtures -bool YES "$CONTENTS/Info.plist"
fi

codesign "${SIGNING_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"
plutil -lint "$CONTENTS/Info.plist"
printf 'Built personal app: %s\n' "$APP"
