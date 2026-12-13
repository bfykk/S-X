#!/bin/bash
# S-X kext 构建：编译 + 多策略链接（不同 Xcode 版本的 kext 链接方式不一样，逐个兜底）
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="S-X"
BUILD="$ROOT/build"
BUNDLE="$BUILD/$NAME.kext"
ARCH="${ARCH:-x86_64}"
SDK="$(xcrun --show-sdk-path)"

# kext 的头不在普通 SDK 里，在 Kernel.framework 的 Headers 下
KH="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
KPH="$SDK/System/Library/Frameworks/Kernel.framework/PrivateHeaders"

mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$BUILD"

echo "==> SDK: $SDK"
echo "==> kext headers: $KH"
ls "$KH/IOKit/IOService.h" 2>/dev/null || echo "!! 找不到 $KH/IOKit/IOService.h"
echo "==> arch: $ARCH"

OBJ="$BUILD/SXDriver.o"
OUT="$BUNDLE/Contents/MacOS/$NAME"

# ---------- 编译 ----------
echo "==> compile"
if ! xcrun clang++ -arch "$ARCH" -isysroot "$SDK" \
    -mkernel -fapple-kext \
    -fno-builtin -fno-common -fno-exceptions -fno-rtti -nostdinc++ \
    -fno-asynchronous-unwind-tables -fno-stack-protector \
    -mmacosx-version-min=10.15 \
    -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT \
    -I "$KH" -I "$KPH" -I "$ROOT/src" -O2 -Wall \
    -c "$ROOT/src/SXDriver.cpp" -o "$OBJ" ; then
    echo "!! 编译失败（上面的报错就是原因）"
    exit 1
fi
echo "==> compile ok"

rm -f "$OUT"
LOG="$BUILD/link.log"
: > "$LOG"

attempt () {
    local desc="$1"; shift
    echo "===== try: $desc" | tee -a "$LOG"
    if "$@" >>"$LOG" 2>&1 && [ -s "$OUT" ]; then
        echo "===== ok: $desc" | tee -a "$LOG"
        return 0
    fi
    echo "===== failed: $desc" | tee -a "$LOG"
    rm -f "$OUT"
    return 1
}

attempt "clang -mkernel -kext" \
    xcrun clang++ -arch "$ARCH" -isysroot "$SDK" -mkernel -nostdlib \
    -Wl,-kext -Wl,-undefined,dynamic_lookup -o "$OUT" "$OBJ" \
|| attempt "ld -r + platform_version" \
    xcrun ld -arch "$ARCH" -r -o "$OUT" "$OBJ" -undefined dynamic_lookup \
    -platform_version macos 10.15 10.15 \
|| attempt "ld -r classic" \
    xcrun ld -arch "$ARCH" -r -o "$OUT" "$OBJ" -undefined dynamic_lookup \
|| attempt "clang -nostdlib -Wl,-r" \
    xcrun clang++ -arch "$ARCH" -isysroot "$SDK" -nostdlib -Wl,-r \
    -Wl,-undefined,dynamic_lookup -o "$OUT" "$OBJ" \
|| attempt "ld -kext" \
    xcrun ld -arch "$ARCH" -kext -o "$OUT" "$OBJ" -undefined dynamic_lookup \
|| true

if [ ! -s "$OUT" ]; then
    echo "!! 链接全部失败，link.log 末尾："
    tail -n 60 "$LOG"
    exit 1
fi

cp "$ROOT/src/Info.plist" "$BUNDLE/Contents/Info.plist"

# 版本号以 VERSION 文件为唯一来源，避免 plist 与发布包不一致
if [ -f "$ROOT/VERSION" ]; then
    VER="$(tr -d ' \r\n' < "$ROOT/VERSION")"
    if [ -n "$VER" ]; then
        /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" "$BUNDLE/Contents/Info.plist" 2>/dev/null || true
        /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VER" "$BUNDLE/Contents/Info.plist" 2>/dev/null || true
        echo "==> kext version = $VER"
    fi
fi

echo "==> 产物:"
ls -l "$OUT"
file "$OUT" || true
lipo -info "$OUT" || true
plutil -lint "$BUNDLE/Contents/Info.plist"

echo "OK  $BUNDLE"
