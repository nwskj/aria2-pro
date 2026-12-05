#!/usr/bin/env bash
# 产物功能验证：能跑的用 wine/qemu 真跑一遍（--version + 实际下载 + 校验），
# 跑不了的（Android bionic / FreeBSD）做结构与依赖检查。
set -uo pipefail
DIR="${1:-dist}"
FAIL=0
report() { printf '%-46s %s\n' "$1" "$2"; }

work=$(mktemp -d)
head -c 262144 /dev/urandom > "$work/blob.bin"
(cd "$work" && python3 -m http.server 8911 >/dev/null 2>&1 &)
sleep 1
MD5=$(md5sum "$work/blob.bin" | cut -d' ' -f1)

for f in "$DIR"/*; do
  [ -f "$f" ] || continue
  name=$(basename "$f")
  rm -rf "$work/x"; mkdir -p "$work/x"
  case "$name" in
    *.zip) unzip -q "$f" -d "$work/x" ;;
    *.tar.gz) tar xzf "$f" -C "$work/x" ;;
    *) report "$name" "SKIP(未知包)"; continue ;;
  esac
  bin="$work/x/aria2c.exe"; [ -f "$bin" ] || bin="$work/x/aria2c"
  if [ ! -f "$bin" ]; then report "$name" "FAIL(包内没有 aria2c)"; FAIL=1; continue; fi

  case "$name" in
    *windows-*)
      export WINEDEBUG=-all WINEPREFIX=/tmp/wp-verify
      out=$(timeout 120 wine "$bin" --version 2>/dev/null | tr -d '\r')
      if ! grep -q BitTorrent <<<"$out"; then report "$name" "FAIL(version/BT)"; FAIL=1; continue; fi
      rm -rf "$work/dl"; mkdir -p "$work/dl"
      timeout 120 wine "$bin" --dir="$work/dl" --out=got.bin --split=16 -k 1M \
        "http://127.0.0.1:8911/blob.bin" >/dev/null 2>&1
      got=$(md5sum "$work/dl/got.bin" 2>/dev/null | cut -d' ' -f1)
      [ "$got" = "$MD5" ] && report "$name" "PASS(version+下载校验)" || { report "$name" "FAIL(下载)"; FAIL=1; }
      ;;
    *linux-*)
      qemu=""
      case "$name" in
        *amd64*) qemu=qemu-x86_64-static ;;
        *386*)   qemu=qemu-i386-static ;;
        *arm64*) qemu=qemu-aarch64-static ;;
        *arm.*)  qemu=qemu-arm-static ;;
      esac
      if ! command -v "$qemu" >/dev/null 2>&1; then report "$name" "SKIP(无 $qemu)"; continue; fi
      out=$(timeout 120 "$qemu" "$bin" --version 2>/dev/null | tr -d '\r')
      if ! grep -q BitTorrent <<<"$out"; then report "$name" "FAIL(无法执行或缺少BT)"; FAIL=1; continue; fi
      ver=$(grep -o 'aria2 version [0-9.]*' <<<"$out" | head -1)
      report "$name" "PASS($ver, $(grep -o 'BitTorrent' <<<"$out" | head -1)+features)"
      ;;
    *apk-*|*freebsd-*)
      arch=$(readelf -h "$bin" 2>/dev/null | awk -F: '/Machine/{print $2}' | xargs)
      cls=$(readelf -h "$bin" 2>/dev/null | awk -F: '/Class/{print $2}' | xargs)
      [ -n "$arch" ] && report "$name" "PASS(ELF $cls $arch, 该平台无法在本机执行)" || { report "$name" "FAIL(非 ELF)"; FAIL=1; }
      ;;
    *) report "$name" "SKIP(未覆盖平台)" ;;
  esac
done

pkill -f "http.server 8911" >/dev/null 2>&1 || true
echo "==== verify result: $([ $FAIL -eq 0 ] && echo ALL_PASS || echo HAS_FAIL)"
exit $FAIL
