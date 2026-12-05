#!/usr/bin/env bash
# 通用交叉编译脚本：由 TARGET 环境变量驱动（不改动任何源码）
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/env.sh"
ROOT="$(cd "$HERE/.." && pwd)"
SRC="$BUILD/src"; mkdir -p "$SRC"
CACHE="$ROOT/.cache/src"; mkdir -p "$CACHE"

# autopoint 缺失时用空壳顶上（po/ 与 gettext 辅助文件由 ci/ 提供，不改 configure.ac）
if ! command -v autopoint >/dev/null 2>&1; then
  mkdir -p "$BUILD/bin"
  printf '#!/bin/sh\nexit 0\n' > "$BUILD/bin/autopoint"
  chmod +x "$BUILD/bin/autopoint"
  export PATH="$BUILD/bin:$PATH"
fi

echo "### target=$TARGET family=$FAMILY triple=$TRIPLE tls=$TLS openssl_target=$OPENSSL_TARGET"
echo "### CC=$CC CXX=$CXX"

dl() { # 依赖压缩包统一缓存，跨目标复用，不再重复下载
  [ -s "$CACHE/$2" ] || curl -fsSL --retry 5 --retry-delay 3 -o "$CACHE/$2" "$1"
  [ -s "$SRC/$2" ] || ln -sf "$CACHE/$2" "$SRC/$2"
}

ZLIB_VER=1.3.1; EXPAT_VER=2.6.4; CARES_VER=1.34.2; SSH2_VER=1.11.1; SSL_VER=1.1.1w
dl "https://github.com/madler/zlib/releases/download/v${ZLIB_VER}/zlib-${ZLIB_VER}.tar.gz" zlib.tar.gz
dl "https://github.com/libexpat/libexpat/releases/download/R_2_6_4/expat-${EXPAT_VER}.tar.gz" expat.tar.gz
dl "https://github.com/c-ares/c-ares/releases/download/v${CARES_VER}/c-ares-${CARES_VER}.tar.gz" cares.tar.gz
dl "https://github.com/libssh2/libssh2/releases/download/libssh2-${SSH2_VER}/libssh2-${SSH2_VER}.tar.gz" ssh2.tar.gz
dl "https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1w/openssl-${SSL_VER}.tar.gz" openssl.tar.gz

rm -rf "$SRC/zlib" "$SRC/expat" "$SRC/cares" "$SRC/ssh2" "$SRC/openssl"
mkdir -p "$SRC/zlib" "$SRC/expat" "$SRC/cares" "$SRC/ssh2" "$SRC/openssl"
tar xf "$SRC/zlib.tar.gz"    -C "$SRC/zlib"    --strip-components=1
tar xf "$SRC/expat.tar.gz"   -C "$SRC/expat"   --strip-components=1
tar xf "$SRC/cares.tar.gz"   -C "$SRC/cares"   --strip-components=1
tar xf "$SRC/ssh2.tar.gz"    -C "$SRC/ssh2"    --strip-components=1
tar xf "$SRC/openssl.tar.gz" -C "$SRC/openssl" --strip-components=1

if [ "$FAMILY" = android ]; then
  CMAKE_ARGS=(
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake"
    -DANDROID_ABI="$ANDROID_ABI"
    -DANDROID_PLATFORM=android-33
    -DANDROID_STL=c++_static
    -DCMAKE_INSTALL_PREFIX="$PF"
    -DCMAKE_INSTALL_LIBDIR=lib
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_PREFIX_PATH="$PF"
    -DCMAKE_C_FLAGS="-O2 -I$PF/include"
  )
else
  CMAKE_ARGS=(
    -DCMAKE_INSTALL_PREFIX="$PF"
    -DCMAKE_INSTALL_LIBDIR=lib
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_SYSTEM_NAME="$CMAKE_SYSTEM"
    -DCMAKE_C_COMPILER="$CC"
    -DCMAKE_C_FLAGS="-O2 -I$PF/include $EXTRA_CPPFLAGS"
    -DCMAKE_PREFIX_PATH="$PF"
  )
fi

echo "### 1/5 zlib"
if [ -f "$PF/lib/libz.a" ] || [ -f "$PF/lib/libzlibstatic.a" ]; then echo "  cached"; else
cmake -S "$SRC/zlib" -B "$SRC/zlib/build" "${CMAKE_ARGS[@]}" -DBUILD_SHARED_LIBS=OFF -DZLIB_BUILD_EXAMPLES=OFF > "$BUILD/zlib.log" 2>&1
cmake --build "$SRC/zlib/build" -j"$(nproc)" >> "$BUILD/zlib.log" 2>&1
cmake --install "$SRC/zlib/build" >> "$BUILD/zlib.log" 2>&1
fi
# Windows 下 zlib 静态库名是 libzlibstatic.a，补一个 -lz 需要的 libz.a
[ -f "$PF/lib/libz.a" ] || { [ -f "$PF/lib/libzlibstatic.a" ] && ln -sf libzlibstatic.a "$PF/lib/libz.a"; }

echo "### 2/5 expat"
if [ -f "$PF/lib/libexpat.a" ]; then echo "  cached"; else
cmake -S "$SRC/expat" -B "$SRC/expat/build" "${CMAKE_ARGS[@]}" \
  -DEXPAT_BUILD_TOOLS=OFF -DEXPAT_BUILD_EXAMPLES=OFF -DEXPAT_BUILD_TESTS=OFF -DEXPAT_SHARED_LIBS=OFF > "$BUILD/expat.log" 2>&1
cmake --build "$SRC/expat/build" -j"$(nproc)" >> "$BUILD/expat.log" 2>&1
cmake --install "$SRC/expat/build" >> "$BUILD/expat.log" 2>&1
fi

echo "### 3/5 c-ares"
if [ -f "$PF/lib/libcares.a" ]; then echo "  cached"; else
cmake -S "$SRC/cares" -B "$SRC/cares/build" "${CMAKE_ARGS[@]}" \
  -DCARES_STATIC=ON -DCARES_SHARED=OFF -DCARES_BUILD_TESTS=OFF -DCARES_BUILD_TOOLS=OFF -DCARES_BUILD_CONTAINER_EXAMPLES=OFF > "$BUILD/cares.log" 2>&1
cmake --build "$SRC/cares/build" -j"$(nproc)" >> "$BUILD/cares.log" 2>&1
cmake --install "$SRC/cares/build" >> "$BUILD/cares.log" 2>&1
fi

if [ "$TLS" = openssl ]; then
  echo "### 4a/5 openssl ($OPENSSL_TARGET)"
  if [ -f "$PF/lib/libssl.a" ]; then
    echo "  cached"
  elif [ "$FAMILY" = android ]; then
    # OpenSSL 的 Configure 只认 <prefix>gcc 这类命名，Android 用 clang，先做软链接层
    XBIN="$BUILD/xbin"; mkdir -p "$XBIN"
    for tool in gcc cc g++ c++ ar ranlib strip; do
      case "$tool" in
        gcc|cc)  tgt=clang ;;
        g++|c++) tgt=clang++ ;;
        ar)      tgt=llvm-ar ;;
        ranlib)  tgt=llvm-ranlib ;;
        strip)   tgt=llvm-strip ;;
      esac
      ln -sf "${ANDROID_PREFIX}${tgt}" "$XBIN/${TRIPLE}33-$tool"
      ln -sf "${ANDROID_PREFIX}${tgt}" "$XBIN/${TRIPLE}-$tool"
    done
    ( cd "$SRC/openssl" && PATH="$XBIN:$PATH" \
      ./Configure "$OPENSSL_TARGET" --cross-compile-prefix="$XBIN/${TRIPLE}33-" \
        --prefix="$PF" --openssldir="$PF/ssl" no-shared no-tests -D__ANDROID_API__=33 \
        > "$BUILD/openssl.log" 2>&1 && \
      make -j"$(nproc)" build_libs >> "$BUILD/openssl.log" 2>&1 && \
      make install_dev >> "$BUILD/openssl.log" 2>&1 )
  else
    ( cd "$SRC/openssl" && \
      CC="$CC" CXX="$CXX" AR="$AR" RANLIB="$RANLIB" \
      ./Configure "$OPENSSL_TARGET" --prefix="$PF" --openssldir="$PF/ssl" \
        no-shared no-tests no-asm > "$BUILD/openssl.log" 2>&1 && \
      make -j"$(nproc)" build_libs >> "$BUILD/openssl.log" 2>&1 && \
      make install_dev >> "$BUILD/openssl.log" 2>&1 )
  fi
fi

echo "### 4b/5 libssh2"
if [ -f "$PF/lib/libssh2.a" ]; then echo "  cached"; else
if [ "$TLS" = openssl ]; then
  SSH2_CRYPTO=(-DCRYPTO_BACKEND=OpenSSL -DOPENSSL_ROOT_DIR="$PF" -DOPENSSL_USE_STATIC_LIBS=TRUE)
else
  SSH2_CRYPTO=(-DCRYPTO_BACKEND=WinCNG)
fi
cmake -S "$SRC/ssh2" -B "$SRC/ssh2/build" "${CMAKE_ARGS[@]}" "${SSH2_CRYPTO[@]}" \
  -DBUILD_SHARED_LIBS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF > "$BUILD/ssh2.log" 2>&1
cmake --build "$SRC/ssh2/build" -j"$(nproc)" >> "$BUILD/ssh2.log" 2>&1
cmake --install "$SRC/ssh2/build" >> "$BUILD/ssh2.log" 2>&1
fi

echo "### 5/5 aria2"
cd "$ROOT"
# 仓库未附带 4 个 autoconf 宏文件与 gettext 辅助文件，补齐后自生成 configure（不修改源码）
for f in aria2_arg.m4 ax_check_compile_flag.m4 ax_cxx_compile_stdcxx.m4 fallocate.m4; do
  [ -f "m4/$f" ] || cp "$HERE/m4/$f" "m4/$f"
done
[ -f config.rpath ] || cp "$HERE/gettext/config.rpath" ./config.rpath
[ -f ABOUT-NLS ] || cp "$HERE/gettext/ABOUT-NLS" ./ABOUT-NLS
[ -f po/Makefile.in.in ] || cp "$HERE/gettext/po-Makefile.in.in" po/Makefile.in.in
if [ ! -x ./configure ] || grep -q 'ARIA2_ARG_WITH(' ./configure 2>/dev/null; then
  rm -f ./configure
  autoreconf -fi
fi
if [ "$TLS" = openssl ]; then A2_TLS=(--with-openssl --without-gnutls --without-appletls --without-wintls)
else A2_TLS=(--without-openssl --without-gnutls --without-appletls --with-wintls); fi

# 源码树若被就地 configure 过，先清理，避免 "source directory already configured"
if [ -f "$ROOT/config.status" ]; then ( cd "$ROOT" && make distclean >/dev/null 2>&1 || true ); fi

# 独立构建目录，多个目标互不污染
A2BUILD="$BUILD/a2"; rm -rf "$A2BUILD"; mkdir -p "$A2BUILD"; cd "$A2BUILD"
"$ROOT/configure" --build="$(dpkg-architecture -qDEB_BUILD_GNU_TYPE)" --host="$TRIPLE" \
  --prefix="$BUILD/inst" \
  "${A2_TLS[@]}" \
  --enable-bittorrent --enable-metalink --with-libexpat --with-libcares --with-libssh2 \
  --without-libxml2 --without-sqlite3 --disable-nls \
  > "$BUILD/aria2-configure.log" 2>&1
MK_LDFLAGS="$LDFLAGS"
# linux 用 libtool 的 -all-static 才能真正静态链接
[ "$FAMILY" = linux ] && MK_LDFLAGS="$LDFLAGS -all-static"
make -j"$(nproc)" LDFLAGS="$MK_LDFLAGS" > "$BUILD/aria2-make.log" 2>&1

BIN="$A2BUILD/src/aria2c.exe"; [ -f "$BIN" ] || BIN="$A2BUILD/src/aria2c"
"$STRIP" "$BIN" || true
file "$BIN"

echo "### package"
STAGE="$BUILD/stage"; rm -rf "$STAGE"; mkdir -p "$STAGE"
if [ "$FAMILY" = windows ]; then cp "$BIN" "$STAGE/aria2c.exe"; else cp "$BIN" "$STAGE/aria2c"; fi
cp "$ROOT/ci/aria2.conf" "$STAGE/aria2.conf"
cp "$ROOT/ci/README.txt" "$STAGE/README.txt"
cp "$ROOT/ci/cacert.pem" "$STAGE/cacert.pem"
printf '' > "$STAGE/aria2.session"

NAME="${PROJECT}-${VERSION}-${TARGET}.${EXT}"
rm -f "$DIST/$NAME"
if [ "$EXT" = zip ]; then
  ( cd "$STAGE" && zip -q -r "$DIST/$NAME" . )
else
  tar czf "$DIST/$NAME" -C "$STAGE" .
fi
ls -l "$DIST/$NAME"
echo "### done $NAME"
# 及时释放中间产物，避免磁盘撑满
rm -rf "$BUILD/a2" "$BUILD/src" "$BUILD/stage"
