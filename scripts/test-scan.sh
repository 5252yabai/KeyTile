#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d -t KeyTileScanTests)
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -D SCAN_TESTS \
    *.swift Tests/ScanTests.swift -o "$out/check-scan"
"$out/check-scan"
