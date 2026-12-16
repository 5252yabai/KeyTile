#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d -t yodakaScanTests)
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" -D SCAN_TESTS \
    src/*/*.swift Tests/*.swift -o "$out/check-scan"
"$out/check-scan"
