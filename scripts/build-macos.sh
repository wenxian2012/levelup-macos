#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "Build on an Apple Silicon Mac in a native arm64 shell." >&2
    exit 1
fi
for bin in "$PWD"/build/macos-deps/tools/{cmake,ninja}/*/bin; do
    if [[ -d "$bin" ]]; then export PATH="$PATH:$bin"; fi
done
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
preset="${LEVELUP_MACOS_PRESET:-macos-native-release}"
for tool in cmake ninja; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 1; }
done

deps="$PWD/build/macos-deps"
prefix="$deps/prefix"
jobs="${LEVELUP_BUILD_JOBS:-8}"
rtc_revision=2afeedc70878043bcd59d2d726e1476824f687c3
mkdir -p "$deps" "$prefix"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
if [[ ! -f extern/borealis/library/lib/extern/SDL3/CMakeLists.txt ]]; then
    git submodule update --init --recursive extern/borealis
fi

if [[ ! -e "$deps/libdatachannel/.git" ]]; then
    git clone --filter=blob:none --no-checkout https://github.com/paullouisageneau/libdatachannel.git "$deps/libdatachannel"
fi
if [[ "$(git -C "$deps/libdatachannel" rev-parse HEAD)" != "$rtc_revision" ]]; then
    git -C "$deps/libdatachannel" checkout --detach "$rtc_revision"
fi
if [[ ! -f "$deps/libdatachannel/deps/libjuice/CMakeLists.txt" ||
      ! -f "$deps/libdatachannel/deps/libsrtp/CMakeLists.txt" ||
      ! -f "$deps/libdatachannel/deps/usrsctp/CMakeLists.txt" ||
      ! -f "$deps/libdatachannel/deps/plog/CMakeLists.txt" ||
      ! -f "$deps/libdatachannel/deps/json/include/nlohmann/json.hpp" ]]; then
    git -C "$deps/libdatachannel" submodule update --init --recursive
fi

download_source() {
    local url="$1" archive="$2" checksum="$3"
    if [[ ! -f "$archive" ]]; then
        curl -fL --retry 2 "$url" -o "$archive.download"
        mv "$archive.download" "$archive"
    fi
    printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c -
}

if [[ ! -f "$prefix/lib/libssl.a" || ! -f "$prefix/lib/libcrypto.a" ||
      ! -f "$prefix/include/openssl/ssl.h" ]]; then
    archive="$deps/openssl-3.5.6.tar.gz"
    download_source https://codeload.github.com/openssl/openssl/tar.gz/refs/tags/openssl-3.5.6 "$archive" \
        a572efd967f99e2dc8228c46ba45410948d5b9a343f1e0271b9960298982866b
    tar -xzf "$archive" -C "$deps"
    (
        cd "$deps/openssl-openssl-3.5.6"
        export MACOSX_DEPLOYMENT_TARGET=12.0
        ./Configure darwin64-arm64-cc no-shared no-tests no-module --prefix="$prefix" --openssldir=/etc/ssl
        make -j "$jobs" build_libs
        make install_dev
    )
fi

if [[ ! -f "$prefix/lib/libopus.a" || ! -f "$prefix/include/opus/opus.h" ]]; then
    archive="$deps/opus-1.6.1.tar.gz"
    download_source https://codeload.github.com/xiph/opus/tar.gz/refs/tags/v1.6.1 "$archive" \
        bf0b97ec7a65890b8db90ef94c4d6c18de12584c3085031953a10986f5917745
    tar -xzf "$archive" -C "$deps"
    cmake -S "$deps/opus-1.6.1" -B "$deps/opus-build" -G Ninja \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0 \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix"
    cmake --build "$deps/opus-build" --parallel "$jobs"
    cmake --install "$deps/opus-build"
fi

cmake --preset "$preset" \
    -DOPENSSL_ROOT_DIR="$prefix" -DOPENSSL_CRYPTO_LIBRARY="$prefix/lib/libcrypto.a" \
    -DOPENSSL_SSL_LIBRARY="$prefix/lib/libssl.a" -DOPENSSL_INCLUDE_DIR="$prefix/include" \
    -DLEVELUP_OPUS_INCLUDE_DIR="$prefix/include" -DLEVELUP_OPUS_LIBRARY="$prefix/lib/libopus.a" \
    -DCURL_LIBRARY="$sdk/usr/lib/libcurl.tbd" -DCURL_INCLUDE_DIR="$sdk/usr/include"
cmake --build --preset "$preset" --parallel "$jobs"
