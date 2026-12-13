#!/usr/bin/env python3
"""
S-X 睡眠态探测器

从 ACPI 表（DSDT.bin / 原始 AML）里把 _S0.._S5 全部找出来，
读出每个睡眠态的 SLP_TYP，打印成表，并按 S3 的 SLP_TYP 生成 SSDT-SX.dsl。

用法：
    python3 tools/gen_ssdt.py --dsdt /path/DSDT.bin --table
    python3 tools/gen_ssdt.py --dsdt /path/DSDT.bin --out build/SSDT-SX.dsl
"""

import argparse
import os
import struct
import sys

STATES = ["_S0_", "_S1_", "_S2_", "_S3_", "_S4_", "_S5_"]


def read_pkg(buf, off):
    """off 指向 0x12 (PackageOp)，返回 (元素列表, 结束偏移)。只看整数元素。"""
    if off >= len(buf) or buf[off] != 0x12:
        return None, off
    p = off + 1
    lead = buf[p]
    nbytes = lead >> 6
    if nbytes == 0:
        length = lead & 0x3F
        p += 1
    else:
        length = lead & 0x0F
        for i in range(nbytes):
            length |= buf[p + 1 + i] << (4 + 8 * i)
        p += 1 + nbytes
    end = off + 1 + length
    if p >= len(buf):
        return None, end
    count = buf[p]
    p += 1
    vals = []
    for _ in range(count):
        if p >= len(buf):
            break
        op = buf[p]
        if op == 0x0A:
            vals.append(buf[p + 1]); p += 2
        elif op == 0x0B:
            vals.append(struct.unpack_from("<H", buf, p + 1)[0]); p += 3
        elif op == 0x0C:
            vals.append(struct.unpack_from("<I", buf, p + 1)[0]); p += 5
        elif op == 0x00:
            vals.append(0); p += 1
        elif op == 0x01:
            vals.append(1); p += 1
        else:
            break
    return vals, end


def scan(buf):
    found = {}
    for name in STATES:
        pat = b"\x08" + name.encode()
        idx = 0
        while True:
            idx = buf.find(pat, idx)
            if idx < 0:
                break
            vals, _ = read_pkg(buf, idx + 5)
            if vals is not None:
                found[name] = vals
            idx += 5
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dsdt", required=True, help="DSDT.bin / 任意 AML 表")
    ap.add_argument("--table", action="store_true", help="只打印睡眠态表")
    ap.add_argument("--out", default="build/SSDT-SX.dsl")
    ap.add_argument("--template", default="ACPI/SSDT-SX.dsl")
    args = ap.parse_args()

    with open(args.dsdt, "rb") as f:
        buf = f.read()

    found = scan(buf)
    if not found:
        print("!! 没找到任何 _Sx 对象，确认输入是未反编译的 AML 且未做 Rename", file=sys.stderr)
        return 1

    print(f"{'状态':<6}{'SLP_TYP':<10}完整 Package")
    print("-" * 48)
    for name in STATES:
        if name in found:
            v = found[name]
            print(f"{name:<6}0x{v[0]:02X}{'':<6}{v}")
        else:
            print(f"{name:<6}{'-':<10}(未定义)")

    if args.table:
        return 0

    if "_S3_" not in found:
        print("!! 固件里没有 _S3，无法取 SLP_TYP。请先在 BIOS 里找 S3/Modern Standby 开关", file=sys.stderr)
        return 2

    typ = found["_S3_"][0]
    print(f"\n==> 用 _S3 的 SLP_TYP = 0x{typ:02X} 生成 {args.out}")

    with open(args.template, "r", encoding="utf-8") as f:
        dsl = f.read()
    dsl = dsl.replace("__SLP_TYP__", f"0x{typ:02X}")

    d = os.path.dirname(args.out)
    if d:
        os.makedirs(d, exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write(dsl)
    print("    完成。接着：iasl -p build/SSDT-SX.aml " + args.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
