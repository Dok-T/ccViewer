#!/bin/bash
# The parts of a file that an upload sends.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library RemoteCloud/RemoteCloud/FilePart.swift tests/FilePartTests.swift -o "$build_dir/file-part-tests"
"$build_dir/file-part-tests"
