#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p output
output=$(realpath output)
export PKG_CONFIG_PATH=$output/lib/pkgconfig

mkdir -p build/ffmpeg
cd build/ffmpeg
# without -arch the compiler builds for the processor of the Mac
../../ffmpeg/configure \
	--cc="$(xcrun --sdk iphoneos -f clang) -arch arm64" \
	--enable-cross-compile --disable-debug --disable-programs --disable-doc \
	--enable-pic \
	--prefix="$output" --target-os=darwin --arch=arm64 \
	--sysroot="$(xcrun --sdk iphoneos --show-sdk-path)" \
	--disable-audiotoolbox --enable-libaribcaption \
	--extra-cflags="-mios-version-min=17.0" \
	--extra-ldflags="-mios-version-min=17.0"
make -j$(getconf _NPROCESSORS_ONLN) install
