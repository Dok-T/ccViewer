#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 RemoteCloud/RemoteCloud/LocationNames.swift tests/LocationNamesTests.swift -o "$build_dir/location-names-tests"
"$build_dir/location-names-tests"
