#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

cd "$REPO_ROOT/Tools/MacWebcamBridge"
PORT="8765"
CHECK_PORT="1"

if [[ "${1:-}" == "--list-cameras" ]]; then
  CHECK_PORT="0"
elif [[ "${1:-}" =~ ^[0-9]+$ ]]; then
  PORT="$1"
fi

if [[ "$CHECK_PORT" == "1" ]] && command -v lsof >/dev/null 2>&1; then
  EXISTING_PID="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1 || true)"
  if [[ -n "$EXISTING_PID" ]]; then
    echo "Port $PORT is already in use by process $EXISTING_PID."
    echo "Stop the old bridge first, or run: kill $EXISTING_PID"
    exit 1
  fi
fi

echo "Cleaning MacWebcamBridge build artifacts..."
swift package clean

echo "Building MacWebcamBridge..."
swift build -c release --product MacWebcamBridge

BRIDGE_BIN="$(swift build -c release --show-bin-path)/MacWebcamBridge"
exec "$BRIDGE_BIN" "$@"
