#!/bin/zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
RUNNING_PID="$(pgrep -x WorkHub | head -n 1 || true)"
if [[ -n "$RUNNING_PID" ]]; then
    printf 'Work Hub is already running (PID %s). Quit that copy before updating.\n' "$RUNNING_PID" >&2
    exit 1
fi
# One canonical bundle and signing identity across personal builds.
WORKHUB_APP_OUTPUT="$ROOT/dist/Work Hub.app" ./scripts/package-app.sh
open "$ROOT/dist/Work Hub.app"
printf 'Opened the personal Work Hub build: %s\n' "$ROOT/dist/Work Hub.app"
