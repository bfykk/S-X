#!/bin/bash
# 把 SDK 里 ACPI 相关头文件的公开接口倒出来，用于确认 kext 能调什么
SDK="$(xcrun --show-sdk-path)"
KH="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
OUT=""$1""
OUT="${1:-CI-ACPI-HEADERS.txt}"
: > "$OUT"
{
  echo "#### SDK: $SDK"
  echo "#### ls IOKit/acpi"
  ls -l "$KH/IOKit/acpi/" 2>/dev/null || echo "(no IOKit/acpi)"
  for h in IOACPIPlatformExpert IOACPIPlatformDevice IOACPIObject; do
    f="$KH/IOKit/acpi/$h.h"
    echo ""
    echo "#### ===== $h.h ====="
    if [ -f "$f" ]; then
      grep -vE '^\s*//|^\s*\*|^/\*' "$f" | sed -n '1,260p'
    else
      echo "(missing)"
    fi
  done
  echo ""
  echo "#### grep getACPITableData / acpiEvaluate"
  grep -rn "getACPITableData\|acpiEvaluateObject\|getACPINameSpace\|writeAddressSpace" "$KH" 2>/dev/null | head -n 80
} >> "$OUT" 2>&1
cat "$OUT"
