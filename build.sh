#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=build/yodaka.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Resources/yodaka.icns Resources/YodakaTemplate.svg "$app/Contents/Resources/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -O HintCache.swift HintLabels.swift HintScan.swift Hints.swift HintLayout.swift ZoomPage.swift main.swift -o "$app/Contents/MacOS/yodaka"
codesign --force --sign "$(cat .signing-identity)" "$app"
"$app/Contents/MacOS/yodaka" --check
