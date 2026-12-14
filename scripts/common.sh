#!/bin/bash
# Shared build configuration. Source this file from the other scripts.
set -euo pipefail
QRDESIGN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$QRDESIGN_ROOT"
if [[ "$(uname -s)" != Darwin ]]; then
    echo 'QRDesign requires macOS and Apple command line developer tools.' >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo 'Install Apple command line developer tools with: xcode-select --install' >&2
    exit 1
fi
QRDESIGN_TARGET=arm64-apple-macosx14.0
mkdir -p build/module-cache build/objects
compile_bridge() {
    xcrun clang -O2 -target "$QRDESIGN_TARGET" -c Sources/QRDesignBridge.c -o build/objects/QRDesignBridge.o
}
compile_swift() {
    xcrun swiftc -O -module-cache-path build/module-cache -target "$QRDESIGN_TARGET" \
        -import-objc-header Sources/QRDesignBridge.h "$1" build/objects/QRDesignBridge.o -o "$2"
}
