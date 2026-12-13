#!/bin/bash
# S-X kext 构建：编译 + 多策略链接（不同 Xcode 版本的 kext 链接方式不一样，逐个兜底）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="S-X"
VERSION="1.0.0"
BUILD="$ROOT/build"
BUNDLE="$BUILD/$NAME.kext"
ARCH="${ARCH:-x86_64}"
SDK="$(xcrun --show-sdk-path)"
CXX="xcrun clang++"

mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$BUILD"

echo "==> SDK: $SDK"
echo "==> arch: $ARCH"

# ---------- 编译 ----------
"$CXX" -arch "$ARCH" -isysroot "$SDK" \
    -mkernel -fapple-kext \
    -fno-builtin -fno-common -fno-exceptions -fno-rtti -nostdinc++ \
    -fno-asynchronous-unwind-tables -fno-stack-protector \
    -mmacosx-version-min=10.15 \
    -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT \
    -I "$ROOT/src" -O2 -Wall \
    -c "$ROOT/src/SXDriver.cpp" -o "$BUILD/SXDriver.o"

OBJ="$BUILD/SXDriver.o"
OUT="$BUNDLE/Contents/MacOS/$NAME"
rm -f "$OUT"

# ---------- 链接（依次尝试） ----------
link_ok=0

try_link () {
    local desc="$1"; shift
    if "$@" >"$BUILD/link.log" 2>&1; then
        echo "==> link ok: $desc"
        link_ok=1
        return 0
    fi
    echo "==> link failed: $desc"
    return 1
}

# 1) clang -mkernel -kext（新工具链）
try_link "clang -mkernel -Wl,-kext" \
    "$CXX" -arch "$ARCH" -isysroot "$SDK" -mkernel -nostdlib \
    -Wl,-kext -Wl,-undefined,dynamic_lookup -o "$OUT" "$OBJ" || true

# 2) ld -kext
if [ $link_ok -eq 0 ]; then
    try_link "ld -kext" \
        ld -arch "$ARCH" -kext -o "$OUT" "$OBJ" -undefined dynamic_lookup || true
fi

# 3) ld -r（经典 MH_OBJECT，老工具链/最兼容）
if [ $link_ok -eq 0 ]; then
    try_link "ld -r" \
        ld -arch "$ARCH" -r -o "$OUT" "$OBJ" -undefined dynamic_lookup || true
fi

if [ $link_ok -eq 0 ]; then
    echo "!! 链接全部失败，最后一份日志："
    cat "$BUILD/link.log"
    exit 1
fi

cp "$ROOT/src/Info.plist" "$BUNDLE/Contents/Info.plist"

echo "==> 产物:"
ls -l "$OUT"
file "$OUT" || true
lipo -info "$OUT" || true
plutil -lint "$BUNDLE/Contents/Info.plist"

echo "OK  $BUNDLE"
