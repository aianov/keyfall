#!/bin/bash
# Builds Keyfall in Release and installs it on an iPhone (it must be unlocked).
# Signing goes through an App Store Connect API key, so Xcode does not need to be logged in.
# Set ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID and DEVICE, or put them into tools/local.env.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f tools/local.env ] && source tools/local.env
: "${ASC_KEY_PATH:?set ASC_KEY_PATH}" "${ASC_KEY_ID:?set ASC_KEY_ID}" "${ASC_ISSUER_ID:?set ASC_ISSUER_ID}" "${DEVICE:?set DEVICE}"
xcodegen generate >/dev/null
nice -n 10 xcodebuild -project Keyfall.xcodeproj -scheme Keyfall -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" -jobs 6 build 2>&1 | grep -E " error:|BUILD (SUCCEEDED|FAILED)"
xcrun devicectl device install app --device "$DEVICE" build/Build/Products/Release-iphoneos/Keyfall.app | tail -3
