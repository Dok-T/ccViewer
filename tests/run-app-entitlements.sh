#!/bin/bash
# Whether a signature allows iCloud: iOS ends an app that opens CloudKit without it.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library RemoteCloud/RemoteCloud/AppEntitlements.swift tests/AppEntitlementsTests.swift -o "$build_dir/tests"
"$build_dir/tests"

# on a Mac also with real signatures: the one of the app, and the one that sideloading leaves
if command -v codesign >/dev/null; then
  for name in CryptCloudViewer/CryptCloudViewer:yes FilesExtension/FilesExtension:no; do
    program=$build_dir/$(basename "${name%:*}")
    cp "$build_dir/tests" "$program"
    codesign --force --sign - --entitlements "CryptCloudViewer/${name%:*}.entitlements" --generate-entitlement-der "$program"
    "$build_dir/tests" "$program" "${name#*:}"
  done
fi
