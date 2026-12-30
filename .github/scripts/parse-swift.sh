#!/bin/bash
# Syntax check of every module. Does not type-check: that needs the iOS SDK (see build.yml).
set -euo pipefail
cd "$(dirname "$0")/../.."
for module in CryptCloudViewer/CryptCloudViewer CryptCloudViewer/FilesExtension RemoteCloud/RemoteCloud ffconverter/ffconverter ffplayer/ffplayer; do
  mapfile -d '' files < <(find "$module" -name '*.swift' -print0)
  if [ "${#files[@]}" -eq 0 ]; then echo "::error::no Swift file in $module"; exit 1; fi
  echo "$module: ${#files[@]} files"
  swiftc -parse "${files[@]}"
done
