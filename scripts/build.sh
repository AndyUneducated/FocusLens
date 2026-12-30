#!/bin/bash
# Generates the Xcode project and builds FocusLens. Usage: scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
xcodegen generate --quiet
# The exit status is xcodebuild's, not grep's: a failed build must stop whatever runs next.
set +e
xcodebuild -project FocusLens.xcodeproj -scheme FocusLens -configuration "$CONFIG" \
  -derivedDataPath build build 2>&1 | grep -E ": error:|BUILD (SUCCEEDED|FAILED)"
status=${PIPESTATUS[0]}
set -e
if [ "$status" -ne 0 ]; then
  echo "Build failed (xcodebuild exit $status)" >&2
  exit "$status"
fi
echo "App: build/Build/Products/$CONFIG/FocusLens.app"
