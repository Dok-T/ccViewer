#!/bin/bash
# What the extension for the Files app remembers of a location.
# On Linux it needs the headers of SQLite (libsqlite3-dev).
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
modules=()
if [ "$(uname)" = Linux ]; then
    modules=(-I tests/sqlite)
fi
swiftc -swift-version 5 -parse-as-library ${modules[@]+"${modules[@]}"} CryptCloudViewer/FilesExtension/FileJournal.swift tests/FileJournalTests.swift -o "$build_dir/file-journal-tests"
"$build_dir/file-journal-tests"
