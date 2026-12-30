#!/bin/bash
# Split files, folders shown as one, and the ids of storages made on other storages.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library RemoteCloud/RemoteCloud/Layers.swift tests/LayersTests.swift -o "$build_dir/layers-tests"
"$build_dir/layers-tests"
