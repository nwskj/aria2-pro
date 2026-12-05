#!/usr/bin/env bash
# 统一解析目标环境变量；被 build.sh / package.sh source
set -euo pipefail

TARGET="${TARGET:?TARGET not set}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PF="$ROOT/.prefix-$TARGET"
BUILD="$ROOT/.build-$TARGET"
DIST="$ROOT/dist"
WRAP="$BUILD/wrappers"
mkdir -p "$BUILD" "$PF" "$DIST" "$WRAP"

PROJECT="aria2-pro"
VERSION="${VERSION:-$(sed -n 's/^AC_INIT(\[aria2\],\[\([0-9.]*\)\].*/\1/p' "$ROOT/configure.ac" | head -1)}"
VERSION="${VERSION:-1.37.0}"

TLS="openssl"
OPENSSL_TARGET=""
EXTRA_CPPFLAGS=""
EXTRA_LDFLAGS=""
EXTRA_LIBS=""
STATIC_FLAGS=""
EXT="tar.gz"
CMAKE_SYSTEM="Linux"
SYSROOT=""

mk_wrap() { # name, command...
  local name=$1; shift
  { echo '#!/bin/sh'; echo "exec $* \"\$@\""; } > "$WRAP/$name"
  chmod +x "$WRAP/$name"
}

case "$TARGET" in
  windows-*)
    FAMILY=windows; CMAKE_SYSTEM=Windows; TLS=wintls; EXT=zip
    EXTRA_CPPFLAGS="-DCARES_STATICLIB -DLIBSSH2_WINCNG_STATIC"
    EXTRA_LIBS="-lws2_32 -lcrypt32 -lsecur32 -ladvapi32 -liphlpapi -lgdi32 -luser32 -lshell32"
    ;;
  linux-*)
    FAMILY=linux; CMAKE_SYSTEM=Linux; EXT=tar.gz; STATIC_FLAGS="-static"
    ;;
  freebsd-*)
    FAMILY=freebsd; CMAKE_SYSTEM=FreeBSD; EXT=tar.gz
    ;;
  apk-*)
    FAMILY=android; CMAKE_SYSTEM=Android; EXT=zip; TLS=openssl
    NDK="${NDK:-/opt/android-ndk}"
    TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
    ;;
esac

case "$TARGET" in
  windows-amd64)
    TRIPLE=x86_64-w64-mingw32; P=x86_64-w64-mingw32
    CC=${P}-gcc; CXX=${P}-g++; AR=${P}-ar; RANLIB=${P}-ranlib; STRIP=${P}-strip
    STATIC_FLAGS="-static -static-libgcc -static-libstdc++"
    ;;
  windows-386)
    TRIPLE=i686-w64-mingw32; P=i686-w64-mingw32
    CC=${P}-gcc; CXX=${P}-g++; AR=${P}-ar; RANLIB=${P}-ranlib; STRIP=${P}-strip
    STATIC_FLAGS="-static -static-libgcc -static-libstdc++"
    ;;
  windows-arm64)
    TRIPLE=aarch64-w64-mingw32
    export PATH="/opt/llvm-mingw/bin:$PATH"
    CC=aarch64-w64-mingw32-clang; CXX=aarch64-w64-mingw32-clang++
    AR=llvm-ar; RANLIB=llvm-ranlib; STRIP=llvm-strip
    STATIC_FLAGS="-static"; EXTRA_LDFLAGS="-static"
    ;;
  linux-amd64)
    TRIPLE=x86_64-linux-gnu; CC=gcc; CXX=g++; AR=ar; RANLIB=ranlib; STRIP=strip
    OPENSSL_TARGET=linux-x86_64
    ;;
  linux-386)
    TRIPLE=i386-linux-gnu
    mk_wrap cc gcc -m32; mk_wrap c++ g++ -m32
    CC="$WRAP/cc"; CXX="$WRAP/c++"; AR=ar; RANLIB=ranlib; STRIP=strip
    OPENSSL_TARGET=linux-x86
    ;;
  linux-arm64)
    TRIPLE=aarch64-linux-gnu
    CC=aarch64-linux-gnu-gcc; CXX=aarch64-linux-gnu-g++
    AR=aarch64-linux-gnu-ar; RANLIB=aarch64-linux-gnu-ranlib; STRIP=aarch64-linux-gnu-strip
    OPENSSL_TARGET=linux-aarch64
    ;;
  linux-arm)
    TRIPLE=arm-linux-gnueabihf
    CC=arm-linux-gnueabihf-gcc; CXX=arm-linux-gnueabihf-g++
    AR=arm-linux-gnueabihf-ar; RANLIB=arm-linux-gnueabihf-ranlib; STRIP=arm-linux-gnueabihf-strip
    OPENSSL_TARGET=linux-armv4
    ;;
  freebsd-*)
    case "$TARGET" in
      freebsd-amd64) FB_ARCH=amd64; FB_REL=14.4-RELEASE; TRIPLE=x86_64-unknown-freebsd14; OPENSSL_TARGET=BSD-x86_64 ;;
      freebsd-386)   FB_ARCH=i386;  FB_REL=14.4-RELEASE; TRIPLE=i386-unknown-freebsd14;   OPENSSL_TARGET=BSD-x86 ;;
      freebsd-arm64) FB_ARCH=arm64; FB_REL=14.4-RELEASE; TRIPLE=aarch64-unknown-freebsd14; OPENSSL_TARGET=BSD-aarch64 ;;
      freebsd-arm)   FB_ARCH=armv7; FB_REL=13.5-RELEASE; TRIPLE=armv7-unknown-freebsd13;  OPENSSL_TARGET=BSD-generic32 ;;
    esac
    SYSROOT="/opt/freebsd-sysroot/$FB_ARCH"
    mk_wrap cc clang-15 --target="$TRIPLE" --sysroot="$SYSROOT" --ld-path=/usr/bin/ld.lld-15
    mk_wrap c++ clang++-15 --target="$TRIPLE" --sysroot="$SYSROOT" -stdlib=libc++ --ld-path=/usr/bin/ld.lld-15
    CC="$WRAP/cc"; CXX="$WRAP/c++"
    AR=llvm-ar-15; RANLIB=llvm-ranlib-15; STRIP=llvm-strip-15
    EXTRA_CPPFLAGS="-I$SYSROOT/usr/include"
    EXTRA_LDFLAGS="-L$SYSROOT/usr/lib -L$SYSROOT/lib"
    EXTRA_LIBS="-lexecinfo -lpthread"
    ;;
  apk-arm64)
    TRIPLE=aarch64-linux-android; ANDROID_ABI=arm64-v8a
    ANDROID_PREFIX="$TOOLCHAIN/bin/aarch64-linux-android33-"
    CC="${ANDROID_PREFIX}clang"; CXX="${ANDROID_PREFIX}clang++"
    OPENSSL_TARGET=android-arm64
    ;;
  apk-x86)
    TRIPLE=i686-linux-android; ANDROID_ABI=x86
    ANDROID_PREFIX="$TOOLCHAIN/bin/i686-linux-android33-"
    CC="${ANDROID_PREFIX}clang"; CXX="${ANDROID_PREFIX}clang++"
    OPENSSL_TARGET=android-x86
    ;;
  *) echo "unknown TARGET=$TARGET" >&2; exit 1 ;;
esac

if [ "$FAMILY" = android ]; then
  export ANDROID_NDK_HOME="$NDK" NDK
  AR="$TOOLCHAIN/bin/llvm-ar"; RANLIB="$TOOLCHAIN/bin/llvm-ranlib"; STRIP="$TOOLCHAIN/bin/llvm-strip"
  EXTRA_CPPFLAGS="-D__ANDROID_API__=33"
  EXTRA_LDFLAGS=""
  LIBS=""
fi

export CC CXX AR RANLIB STRIP TRIPLE FAMILY TLS OPENSSL_TARGET SYSROOT PF BUILD DIST VERSION PROJECT ANDROID_ABI ANDROID_PREFIX NDK TOOLCHAIN
export PKG_CONFIG_PATH="$PF/lib/pkgconfig"
export CPPFLAGS="-I$PF/include $EXTRA_CPPFLAGS"
export LDFLAGS="-L$PF/lib $EXTRA_LDFLAGS"
export LIBS="$EXTRA_LIBS"
