#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=build/KeyTile.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -O HintCache.swift HintLabels.swift HintScan.swift Hints.swift HintLayout.swift ZoomPage.swift main.swift -o "$app/Contents/MacOS/KeyTile"
codesign --force --sign "$(cat .signing-identity)" "$app"
"$app/Contents/MacOS/KeyTile" --check
