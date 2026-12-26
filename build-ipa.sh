#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo 'Error: Xcode is required. Run this script on a Mac with Xcode installed.' >&2
  exit 1
fi
mkdir -p build/Payload
xcodebuild -project EdgesCustomApp.xcodeproj -scheme EdgesCustomApp -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
APP="build/DerivedData/Build/Products/Release-iphoneos/EdgesCustomApp.app"
if [ ! -d "$APP" ]; then echo 'Compiled app not found' >&2; exit 1; fi
cp -R "$APP" build/Payload/
(cd build && /usr/bin/zip -qr ../EdgesCustomApp-unsigned.ipa Payload)
echo "Created: $(pwd)/EdgesCustomApp-unsigned.ipa"
echo 'Unsigned IPA: sign it with a valid certificate and provisioning profile before installing.'
