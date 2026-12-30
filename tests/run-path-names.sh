#!/bin/bash
# The names made for the Shortcuts actions and the photo backup.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library CryptCloudViewer/CryptCloudViewer/PathNames.swift tests/PathNamesTests.swift -o "$build_dir/path-names-tests"
"$build_dir/path-names-tests"
