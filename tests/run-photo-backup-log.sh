#!/bin/bash
# What the photo backup remembers, and which photos it may delete.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library CryptCloudViewer/CryptCloudViewer/PathNames.swift CryptCloudViewer/CryptCloudViewer/PhotoBackupLog.swift tests/PhotoBackupLogTests.swift -o "$build_dir/photo-backup-log-tests"
"$build_dir/photo-backup-log-tests"
