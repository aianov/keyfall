#!/bin/bash
# Builds the Mac version of Keyfall in Release and puts it into /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
nice -n 10 xcodebuild -project Keyfall.xcodeproj -scheme KeyfallMac -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/mac -jobs 6 build 2>&1 | grep -E " error:|BUILD (SUCCEEDED|FAILED)"
pkill -x Keyfall || true
rm -rf /Applications/Keyfall.app
cp -R build/mac/Build/Products/Release/Keyfall.app /Applications/
echo "installed /Applications/Keyfall.app"
