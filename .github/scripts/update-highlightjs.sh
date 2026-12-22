#!/bin/bash
# Makes modules/highlight.min.js: the official build with the common languages, then every other language.
# After a change of version, take the new checksum from: npm view @highlightjs/cdn-assets@<version> dist.integrity
set -euo pipefail
version=11.13.0
integrity=MLjGCvvXhQmBPuCFA0UWl7FGwL8mAsHASG6XJ2PdEq2ZGy/bVwEZRejnUIWzvfbtxUFR0ULNYU0jaw6pHjYJPg==

modules=$(cd "$(dirname "$0")/../../CryptCloudViewer/CryptCloudViewer/modules" && pwd)
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
cd "$work_dir"
curl -fsSL -o assets.tgz "https://registry.npmjs.org/@highlightjs/cdn-assets/-/cdn-assets-$version.tgz"
actual=$(openssl dgst -sha512 -binary assets.tgz | openssl base64 -A)
if [ "$actual" != "$integrity" ]; then
  echo "wrong checksum of highlight.js $version: $actual" >&2
  exit 1
fi
tar xzf assets.tgz

cp package/highlight.min.js bundle.js
for file in package/languages/*.min.js; do
  name=$(basename "$file" .min.js)
  if ! grep -q "grmr_${name//-/_}\b" package/highlight.min.js; then
    printf '\n' >> bundle.js
    cat "$file" >> bundle.js
  fi
done
cp bundle.js "$modules/highlight.min.js"
cp package/styles/xcode.min.css "$modules/xcode.min.css"
