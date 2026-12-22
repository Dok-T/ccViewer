#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

install_dir=$(pwd)/install_ios

(
cd openssl

developer=$(xcode-select --print-path)
export CROSS_COMPILE=$developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/
export CROSS_TOP=$developer/Platforms/iPhoneOS.platform/Developer/
export CROSS_SDK=iPhoneOS.sdk
export __CNF_CFLAGS=-fembed-bitcode
export CFLAGS="-miphonesimulator-version-min=17.0"
export CXXFLAGS="-miphonesimulator-version-min=17.0"
export LDFLAGS="-miphonesimulator-version-min=17.0"


./Configure --prefix=$install_dir -no-tests -no-legacy ios64-cross
make -j"$(sysctl -n hw.ncpu)"
make install_sw
make distclean
)

(
cd libssh

cmake -H. -Bbuild -DCMAKE_INSTALL_PREFIX=$install_dir -DBUILD_STATIC_LIB=ON -DBUILD_SHARED_LIBS=OFF -DWITH_EXAMPLES=OFF -DCMAKE_BUILD_TYPE=Release -GXcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_PREFIX_PATH=$install_dir -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_OSX_SYSROOT=iphonesimulator
cmake --build build/ --config Release -- CODE_SIGNING_ALLOWED=NO OTHER_CFLAGS="-fembed-bitcode" ENABLE_BITCODE=YES BITCODE_GENERATION_MODE=bitcode
cmake --install build/
rm -rf build
)

rm -rf install
mkdir install

cp -r install_ios/include install/

mkdir install/lib

liblist=(
  libcrypto.a
  libssh.a
  libssl.a
)

for lib in ${liblist[@]}; do
	echo $lib
	lipo -create install_ios/lib/$lib -output install/lib/$lib
done

rm -rf install_ios

