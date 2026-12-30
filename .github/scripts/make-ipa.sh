#!/bin/bash
# Packs a built app into an unsigned IPA. A sideloading tool signs it with the Apple ID of its user.
# "Unsigned" means without an Apple ID: the app and its extension carry an ad-hoc signature that names their app group,
# since the tools read there what they have to register.
# usage: make-ipa.sh <built .app> <directory for the IPA>
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
app=${1%/}
mkdir -p "$2"
out=$(cd "$2" && pwd)

value() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }

test -s "$app/$(value CFBundleExecutable)"

# Every binary must be made for arm64 devices. Macs with Apple silicon run the same ones.
count=0
while IFS= read -r -d '' file; do
  [[ $(file -b "$file") == Mach-O* ]] || continue
  count=$((count + 1))
  lipo "$file" -verify_arch arm64 || { echo "::error::${file#"$app"/} is not for arm64"; exit 1; }
  build=$(vtool -arch arm64 -show-build "$file")
  grep -Eq 'platform (IOS|2)$|LC_VERSION_MIN_IPHONEOS' <<<"$build" ||
    { echo "::error::${file#"$app"/} is not for iOS devices"; echo "$build"; exit 1; }
done < <(find "$app" -type f -print0)
echo "$count binaries for arm64 iOS devices"
test "$count" -gt 0

# from the inside to the outside, as a signature covers what is inside
entitlements=$root/CryptCloudViewer/FilesExtension/FilesExtension.entitlements
extension=$app/PlugIns/FilesExtension.appex
test -d "$extension"
for code in "$app"/Frameworks/*; do
  codesign --force --sign - --timestamp=none "$code"
done
for code in "$extension" "$app"; do
  codesign --force --sign - --timestamp=none --entitlements "$entitlements" --generate-entitlement-der "$code"
  grep -q group.info.lithium03.ccViewer <<<"$(codesign --display --entitlements - --xml "$code" 2>/dev/null)"
done
codesign --verify --deep --strict --verbose=2 "$app"

ipa=$out/ccViewer-$(value CFBundleShortVersionString)-$(value CFBundleVersion)-unsigned.ipa
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
mkdir "$staging/Payload"
ditto "$app" "$staging/Payload/$(basename "$app")"
rm -f "$ipa"
(cd "$staging" && zip -qry "$ipa" Payload)
unzip -tq "$ipa"
du -h "$ipa"
