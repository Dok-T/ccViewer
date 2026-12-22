#!/bin/bash
# The ciphers of the encrypted folders against data made by rclone, gocryptfs and other libraries.
# On Linux it needs swiftc and libssl-dev; tests/linux stands in for Apple's CommonCrypto.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
flags=()
if [ "$(uname)" = Linux ]; then
  flags=(-I tests/linux)
fi
storages=RemoteCloud/RemoteCloud/Storages
swiftc -swift-version 5 -O ${flags[@]+"${flags[@]}"} "$storages/RcloneCrypto.swift" "$storages/CryptomatorCrypto.swift" \
  tests/CryptoFormatTests.swift -o "$build_dir/crypto-format-tests"
"$build_dir/crypto-format-tests" tests/fixtures
