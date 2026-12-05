#!/usr/bin/env bash
# 安装各目标所需的交叉工具链
set -euo pipefail
TARGET="${1:-$TARGET}"
echo "== setup toolchain for $TARGET"

case "$TARGET" in
  windows-amd64|windows-386)
    sudo apt-get install -y -qq mingw-w64
    ;;
  windows-arm64)
    LLVM_MINGW_VER=20240619
    LLVM_MINGW_FILE=llvm-mingw-${LLVM_MINGW_VER}-ucrt-ubuntu-20.04-x86_64.tar.xz
    curl -fsSL --retry 3 -o /tmp/$LLVM_MINGW_FILE \
      "https://github.com/mstorsjo/llvm-mingw/releases/download/${LLVM_MINGW_VER}/${LLVM_MINGW_FILE}"
    sudo mkdir -p /opt/llvm-mingw
    sudo tar xf /tmp/$LLVM_MINGW_FILE -C /opt/llvm-mingw --strip-components=1
    /opt/llvm-mingw/bin/aarch64-w64-mingw32-clang --version | head -1
    ;;
  linux-amd64)
    : # 本机 gcc 即可
    ;;
  linux-386)
    sudo apt-get install -y -qq gcc-multilib g++-multilib libc6-dev-i386
    ;;
  linux-arm64)
    sudo apt-get install -y -qq gcc-aarch64-linux-gnu g++-aarch64-linux-gnu
    ;;
  linux-arm)
    sudo apt-get install -y -qq gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf
    ;;
  freebsd-*)
    sudo apt-get install -y -qq clang-15 lld-15 llvm-15
    ;;
  *)
    echo "unknown target: $TARGET" >&2; exit 1 ;;
esac

# Android NDK（apk-* 目标）
case "$TARGET" in
  apk-*)
    NDK_VERSION=r25c
    if [ ! -x /opt/android-ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang ]; then
      curl -fsSL --retry 3 -o /tmp/ndk.zip "https://dl.google.com/android/repository/android-ndk-${NDK_VERSION}-linux.zip"
      sudo mkdir -p /opt/android-ndk
      sudo unzip -q /tmp/ndk.zip -d /opt
      sudo rm -rf /opt/android-ndk && sudo mv "/opt/android-ndk-${NDK_VERSION}" /opt/android-ndk
    fi
    /opt/android-ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang --version | head -1
    ;;
esac
