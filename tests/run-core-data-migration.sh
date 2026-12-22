#!/bin/bash
# Compiles the data models and migrates a database of each old version. Needs Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
for name in remote cache playmark; do
  xcrun momc --sdkroot "$(xcrun --sdk macosx --show-sdk-path)" --macosx-deployment-target 14.0 \
    "$PWD/RemoteCloud/RemoteCloud/$name.xcdatamodeld" "$build_dir/$name.momd"
done
swiftc -swift-version 5 tests/CoreDataMigrationTests.swift -o "$build_dir/core-data-tests"
"$build_dir/core-data-tests" "$build_dir"/*.momd
