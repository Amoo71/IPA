#!/bin/bash
# Builds libtorrent and our small C layer as one static library for iOS: Vendor/libbatorrent.a
# usage: build-torrent.sh [iphoneos|iphonesimulator]
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; W="$ROOT/.torrent-build"
SDK="${1:-iphoneos}"; LT_TAG=v2.0.16; BOOST=1.86.0
mkdir -p "$W" Vendor
cd "$W"
[ -d lt ] || git clone -q --depth 1 -b "$LT_TAG" --recurse-submodules --shallow-submodules https://github.com/arvidn/libtorrent.git lt
if [ ! -d boost ]; then
  curl -fsSL --retry 4 -o boost.tgz "https://archives.boost.io/release/$BOOST/source/boost_${BOOST//./_}.tar.gz"
  tar xzf boost.tgz && mv "boost_${BOOST//./_}" boost && rm boost.tgz
fi
cmake -S "$ROOT/scripts/torrent" -B "out-$SDK" -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_POLICY_DEFAULT_CMP0167=OLD \
  -DBoost_INCLUDE_DIR="$W/boost" -DBOOST_ROOT="$W/boost" -DBoost_NO_SYSTEM_PATHS=ON \
  -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
  -DLT_DIR="$W/lt" -DCORE_DIR="$ROOT/BrowserA/Torrent"
cmake --build "out-$SDK" --target bacore torrent-rasterbar
libtool -static -no_warning_for_no_symbols -o "$ROOT/Vendor/libbatorrent.a" $(find "out-$SDK" -name '*.a')
ls -lh "$ROOT/Vendor"
