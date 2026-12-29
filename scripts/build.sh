#!/bin/bash
# Generates the Xcode project and builds FocusLens. Usage: scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
xcodegen generate --quiet
xcodebuild -project FocusLens.xcodeproj -scheme FocusLens -configuration "$CONFIG" \
  -derivedDataPath build build 2>&1 | grep -E "error|warning: unre|BUILD (SUCCEEDED|FAILED)" || true
echo "App: build/Build/Products/$CONFIG/FocusLens.app"
