#!/bin/bash
# The details of video and audio files.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library CryptCloudViewer/CryptCloudViewer/MediaText.swift tests/MediaTextTests.swift -o "$build_dir/media-text-tests"
"$build_dir/media-text-tests"
