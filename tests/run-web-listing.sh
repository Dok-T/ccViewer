#!/bin/bash
# The lists of web servers and of the Internet Archive.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -swift-version 5 -parse-as-library RemoteCloud/RemoteCloud/ListedItem.swift \
  RemoteCloud/RemoteCloud/Storages/WebListing.swift tests/WebListingTests.swift -o "$build_dir/web-listing-tests"
"$build_dir/web-listing-tests"
