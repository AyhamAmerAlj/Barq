#!/bin/bash
# يبني مكتبة chiaki-ng (رخصة AGPL-3.0) واعتمادياتها للآيفون arm64
set -euo pipefail
ROOT=$PWD/rp-build
P=$ROOT/prefix
mkdir -p "$P" && cd "$ROOT"
COMMON=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_PREFIX_PATH="$P"
  -DCMAKE_FIND_ROOT_PATH="$P" -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  -DCMAKE_MACOSX_BUNDLE=OFF)
export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig"

cm() { local src=$1 name=$2; shift 2
  cmake -S "$src" -B "b-$name" "${COMMON[@]}" "$@"
  cmake --build "b-$name" -j4
  cmake --install "b-$name"; }

git clone -q --depth 1 --branch openssl-3.3.2 https://github.com/openssl/openssl
(cd openssl && ./Configure ios64-xcrun no-shared no-tests no-apps -mios-version-min=18.0 --prefix="$P" --libdir=lib \
  && make -j4 >/dev/null && make install_sw >/dev/null)

git clone -q --depth 1 --branch json-c-0.17-20230812 https://github.com/json-c/json-c
cm json-c jsonc -DBUILD_TESTING=OFF -DBUILD_APPS=OFF -DDISABLE_WERROR=ON

git clone -q --depth 1 https://github.com/miniupnp/miniupnp
cm miniupnp/miniupnpc upnp -DUPNPC_BUILD_SHARED=OFF -DUPNPC_BUILD_TESTS=OFF -DUPNPC_BUILD_SAMPLE=OFF

git clone -q --depth 1 --branch release-2.1.12-stable https://github.com/libevent/libevent
cm libevent event -DEVENT__LIBRARY_TYPE=STATIC -DEVENT__DISABLE_TESTS=ON -DEVENT__DISABLE_SAMPLES=ON \
  -DEVENT__DISABLE_BENCHMARK=ON -DEVENT__DISABLE_REGRESS=ON -DEVENT__DISABLE_OPENSSL=ON -DEVENT__DISABLE_MBEDTLS=ON

git clone -q https://github.com/streetpea/chiaki-ng
cd chiaki-ng
git checkout -q 43728af2e639fecb8a7af1cd68c29820a40de973
git submodule update -q --init --depth 1 third-party/nanopb third-party/jerasure third-party/gf-complete third-party/curl
cd ..
cmake -S chiaki-ng -B b-chiaki "${COMMON[@]}" \
  -DCHIAKI_ENABLE_TESTS=OFF -DCHIAKI_ENABLE_CLI=OFF -DCHIAKI_ENABLE_GUI=OFF \
  -DCHIAKI_ENABLE_FFMPEG_DECODER=OFF -DCHIAKI_ENABLE_PI_DECODER=OFF -DCHIAKI_ENABLE_SETSU=OFF \
  -DCHIAKI_ENABLE_STEAMDECK_NATIVE=OFF -DCHIAKI_ENABLE_STEAM_SHORTCUT=OFF -DCHIAKI_ENABLE_SPEEX=OFF \
  -DCHIAKI_LIB_ENABLE_OPUS=OFF -DCHIAKI_USE_SYSTEM_JERASURE=OFF -DCHIAKI_USE_SYSTEM_NANOPB=OFF \
  -DOPENSSL_ROOT_DIR="$P" -DCURL_USE_LIBPSL=OFF -DCURL_USE_LIBSSH2=OFF -DUSE_LIBIDN2=OFF \
  -DUSE_NGHTTP2=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DBUILD_CURL_EXE=OFF -DBUILD_TESTING=OFF
cmake --build b-chiaki --target chiaki-lib -j4
find b-chiaki "$P/lib" -name '*.a' | sort | tee libs.txt
xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=18.0 -O2 -c ../remoteplay/bq.c -o bq.o \
  -Ichiaki-ng/lib/include -Ib-chiaki/lib/include -I"$P/include" -Ichiaki-ng/third-party/curl/include
libtool -static -o libbarqrp.a bq.o $(cat libs.txt)
ls -lh libbarqrp.a
