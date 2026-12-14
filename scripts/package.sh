#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/common.sh"
bash scripts/build.sh
mkdir -p dist
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
COPYFILE_DISABLE=1 ditto -c -k --keepParent build/QRDesign.app "dist/QRDesign-${version}.zip"
printf 'Packaged: %s/dist/QRDesign-%s.zip\n' "$QRDESIGN_ROOT" "$version"
