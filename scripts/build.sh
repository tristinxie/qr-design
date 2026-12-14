#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
compile_bridge
mkdir -p build/QRDesign.app/Contents/MacOS build/QRDesign.app/Contents/Resources
compile_swift Sources/QRDesign.swift build/QRDesign.app/Contents/MacOS/QRDesign
cp Resources/Info.plist build/QRDesign.app/Contents/Info.plist
cp Resources/AppIcon.icns build/QRDesign.app/Contents/Resources/AppIcon.icns
cp THIRD_PARTY_NOTICES.txt build/QRDesign.app/Contents/Resources/ThirdPartyNotices.txt
codesign --force --sign - --identifier local.qrdesign.desktop build/QRDesign.app
codesign --verify --deep --strict build/QRDesign.app
printf 'Built: %s/build/QRDesign.app\n' "$QRDESIGN_ROOT"
