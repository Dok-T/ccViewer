#!/bin/bash
# Packs a built app into an unsigned IPA. A sideloading tool signs it with the Apple ID of its user.
# usage: make-ipa.sh <built .app> <directory for the IPA>
set -euo pipefail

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

ipa=$out/ccViewer-$(value CFBundleShortVersionString)-$(value CFBundleVersion)-unsigned.ipa
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
mkdir "$staging/Payload"
ditto "$app" "$staging/Payload/$(basename "$app")"
rm -f "$ipa"
(cd "$staging" && zip -qry "$ipa" Payload)
unzip -tq "$ipa"
du -h "$ipa"
