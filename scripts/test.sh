#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
case "${1:-}" in
    '') suite=ScanTests ;;
    --ui) suite=UITests ;;
    *) echo 'Usage: bash scripts/test.sh [--ui]' >&2; exit 2 ;;
esac
if [[ "$(uname -m)" != arm64 ]]; then
    echo 'These tests run on an Apple Silicon Mac.' >&2
    exit 1
fi
compile_bridge
mkdir -p build/test-runner
# Reuse the app implementation without its entry point. Test files contain only tests.
if ! grep -q '^// Program entry point\.$' Sources/QRDesign.swift; then
    echo 'The app entry-point marker is missing.' >&2; exit 1
fi
sed '/^\/\/ Program entry point\./,$d' Sources/QRDesign.swift > build/test-runner/main.swift
cat Tests/Fixtures.swift "Tests/${suite}.swift" >> build/test-runner/main.swift
compile_swift build/test-runner/main.swift "build/test-runner/${suite}"
"build/test-runner/${suite}"
