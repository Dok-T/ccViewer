#!/bin/bash
# Google Cast SDK, with a checksum (chromecast.sh does not verify the archive).
set -euo pipefail
cd "$(dirname "$0")/../.."
name=GoogleCastSDK-ios-4.8.4_dynamic
curl -fsSL --retry 3 -o "$name.zip" "https://dl.google.com/dl/chromecast/sdk/ios/$name.zip"
echo "c9c3a794e8585198b59c6bb7da5418a3194ffa1ffa6f9a1cbdf4dc0ea26dc6cf  $name.zip" | shasum -a 256 -c -
unzip -q "$name.zip"
test -d GoogleCast.xcframework/
