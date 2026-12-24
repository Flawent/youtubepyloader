#!/bin/bash
# Builds an unsigned myawloader.ipa for Sideloadly (Sideloadly signs it with your Apple ID):
#
#   ios/scripts/build_ipa.sh          -> ios/build/myawloader.ipa
#
# Run ios/scripts/setup.sh once before this.
set -euo pipefail

IOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$IOS_DIR"

[ -d Python.xcframework ] || { echo "Run ios/scripts/setup.sh first"; exit 1; }
command -v xcodegen >/dev/null && xcodegen generate --quiet

echo "♡ Building (takes a minute or two)..."
xcodebuild -project YouTubePyLoader.xcodeproj -scheme YouTubePyLoader -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build/dd \
    CODE_SIGNING_ALLOWED=NO -quiet build

rm -rf build/ipa build/myawloader.ipa
mkdir -p build/ipa/Payload
cp -R build/dd/Build/Products/Release-iphoneos/YouTubePyLoader.app build/ipa/Payload/
(cd build/ipa && zip -qry ../myawloader.ipa Payload)
rm -rf build/ipa
echo "♡ Done: $IOS_DIR/build/myawloader.ipa  — drop it into Sideloadly ^^"
