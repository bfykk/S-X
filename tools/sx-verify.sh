#!/bin/bash
# S-X 验证采集脚本（macOS）
#   sudo bash sx-verify.sh before   -> 睡眠前
#   sudo pmset sleepnow; sleep 30   -> 睡一下
#   sudo bash sx-verify.sh after    -> 唤醒后
# 结果写到 ~/Desktop/sx-verify-<时间>-<阶段>.txt

PHASE="${1:-before}"
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$HOME/Desktop/sx-verify-$STAMP-$PHASE.txt"

{
echo "S-X verify / phase=$PHASE / $STAMP"
echo "model : $(sysctl -n hw.model 2>/dev/null)"
echo "os    : $(sw_vers -productName 2>/dev/null) $(sw_vers -productVersion 2>/dev/null) build $(sw_vers -buildVersion 2>/dev/null)"
echo "cpu   : $(sysctl -n machdep.cpu.brand_string 2>/dev/null)"

echo
echo "===== 1. kext 是否加载 ====="
kmutil showloaded 2>/dev/null | grep -i "com.sx.sx" || kextstat 2>/dev/null | grep -i "com.sx.sx" || echo "(未加载：查 config.plist Kernel -> Add 和 SecureBootModel)"

echo
echo "===== 2. IORegistry 里的 S-X 属性 ====="
ioreg -lw0 2>/dev/null | grep -i '"S-X' || echo "(没有 S-X 属性，kext 没跑起来或枚举失败)"

echo
echo "===== 3. 内核日志里的 S-X ====="
log show --last 30m --predicate 'eventMessage CONTAINS "S-X"' --style compact 2>/dev/null | tail -40 || echo "(log show 失败)"

echo
echo "===== 4. pmset 设置 ====="
pmset -g 2>/dev/null

echo
echo "===== 5. 睡眠/唤醒轨迹 ====="
pmset -g log 2>/dev/null | grep -iE "Sleep|Wake|DarkWake" | tail -60

echo
echo "===== 6. 唤醒原因 ====="
log show --last 2h --predicate 'eventMessage CONTAINS "Wake reason"' --style compact 2>/dev/null | tail -20 || echo "(无)"

echo
echo "===== 7. 电源断言（谁在挡睡眠）====="
pmset -g assertions 2>/dev/null | sed -n '1,40p'

echo
echo "===== 8. 最近 10 条睡眠明细 ====="
pmset -g log 2>/dev/null | grep -iE "Sleep|Wake" | tail -10

echo
echo "done."
} 2>&1 | tee "$OUT"

echo
echo "已保存: $OUT"
