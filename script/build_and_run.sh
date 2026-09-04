#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="CodexWave"
BUNDLE_ID="com.codexwave.CodexWave"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/.build/CodexWave.app"
APP_EXECUTABLE="$APP_BUNDLE/Contents/MacOS/CodexWave"

case "$MODE" in
    run|--debug|debug|--logs|logs|--telemetry|telemetry|--verify|verify) ;;
    *)
        echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
        exit 2
        ;;
esac

/usr/bin/pkill -x "$APP_NAME" >/dev/null 2>&1 || true
"$ROOT_DIR/build-app.sh"

open_app() {
    /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
    run)
        open_app
        ;;
    --debug|debug)
        /usr/bin/xcrun lldb -- "$APP_EXECUTABLE"
        ;;
    --logs|logs)
        open_app
        /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
        ;;
    --telemetry|telemetry)
        open_app
        /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
        ;;
    --verify|verify)
        open_app
        /bin/sleep 1
        /usr/bin/pgrep -x "$APP_NAME" >/dev/null
        echo "$APP_NAME is running from $APP_BUNDLE"
        ;;
esac
