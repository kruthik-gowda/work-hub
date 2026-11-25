#!/bin/zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
APP="$ROOT/dist/Work Hub Audio Sample.app"
if /bin/ps -axo comm= | /usr/bin/awk -v expected="$APP/Contents/MacOS/WorkHubAudioSample" '$0 == expected { found = 1 } END { exit !found }'; then
    printf '%s\n' 'Quit the Audio Sample utility before replacing it.' >&2
    exit 2
fi
BUILD_ALL=0 swift build -c release --product WorkHubAudioSample
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/WorkHubAudioSample "$APP/Contents/MacOS/WorkHubAudioSample"
if [[ -f 'dist/Work Hub.app/Contents/Resources/AppIcon.icns' ]]; then
    cp 'dist/Work Hub.app/Contents/Resources/AppIcon.icns' "$APP/Contents/Resources/AppIcon.icns"
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Work Hub Audio Sample</string>
<key>CFBundleDisplayName</key><string>Work Hub Audio Sample</string>
<key>CFBundleIdentifier</key><string>com.local.workhub.audio-sample</string>
<key>CFBundleExecutable</key><string>WorkHubAudioSample</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1.1.0</string>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>Keep an explicitly selected, participant-approved app-audio sample of up to ten minutes locally to investigate transcription quality. No microphone or video is captured.</string>
</dict></plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign 'Work Hub Local Development Signing' "$APP"
codesign --verify --deep --strict "$APP"
printf '%s\n' "$APP"
