#!/bin/bash
# The names of encrypted folders in a real database. Needs Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
xcrun momc --sdkroot "$(xcrun --sdk macosx --show-sdk-path)" --macosx-deployment-target 14.0 \
  "$PWD/RemoteCloud/RemoteCloud/remote.xcdatamodeld" "$build_dir/remote.momd"
swiftc -swift-version 5 -parse-as-library RemoteCloud/RemoteCloud/SealedNames.swift RemoteCloud/RemoteCloud/RemoteData.swift \
  tests/SealedNamesTests.swift -o "$build_dir/sealed-names-tests"
"$build_dir/sealed-names-tests" "$build_dir/remote.momd"
