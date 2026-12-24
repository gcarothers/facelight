#!/usr/bin/env bash
# Copyright 2026 Gavin Carothers
# SPDX-License-Identifier: Apache-2.0
# Builds FaceLight for release and installs it to /Applications, replacing any running copy.
# Run the hardware check first (see README): this script does not touch the lights.
set -euo pipefail

usage() {
    cat <<'HELP'
usage: scripts/install.sh

Builds FaceLight (Release) and installs it as /Applications/FaceLight.app:
  1. regenerates the Xcode project with XcodeGen
  2. builds into build/ (full log: build/install.log)
  3. quits a running FaceLight
  4. copies the app to /Applications and opens it

Use it after changing FaceLight, once `swift test` and facelight-check pass.
Needs Xcode 27.3 and XcodeGen.
HELP
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then usage; exit 0; fi
if [[ $# -gt 0 ]]; then usage >&2; exit 2; fi

cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "error: xcodegen not found (brew install xcodegen)" >&2; exit 1; }

mkdir -p build
log=build/install.log
echo "Building FaceLight (Release)…"
if ! { xcodegen generate && xcodebuild -project FaceLight.xcodeproj -scheme FaceLight -configuration Release \
        -derivedDataPath build build; } >"$log" 2>&1; then
    echo "error: build failed (full log: $log). Compiler errors:" >&2
    grep -E '^[^ ].*: error: ' "$log" | sort -u | head -20 >&2 || tail -20 "$log" >&2
    exit 1
fi

osascript -e 'if application id "name.carothers.FaceLight" is running then quit app id "name.carothers.FaceLight"' >/dev/null
ditto build/Build/Products/Release/FaceLight.app /Applications/FaceLight.app
open /Applications/FaceLight.app
echo "Installed /Applications/FaceLight.app"
