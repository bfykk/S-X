/*
 * SSDT-SX.dsl — S-X 睡眠态统一层
 *
 * 目标：无论上层请求 S0 / S1 / S2 / S4 中任何一个睡眠态，写进 PM1_CNT 的
 *       SLP_TYP 都是本机 S3 的值 —— 也就是"任何睡眠态都落到 S3"。
 *
 * 前提（必须由 OpenCore 的 ACPI -> Patch 先完成）：
 *   DSDT 里原本的 \_S0_ \_S1_ \_S2_ \_S4_ 已被改名成 XS0_ XS1_ XS2_ XS4_，
 *   否则这里的 Name 会和固件里的同名对象冲突（AE_ALREADY_EXISTS）。
 *
 * 不动的：\_S3_（保持固件原值）、\_S5_（关机，不能改成睡眠）
 *
 * __SLP_TYP__ 由构建时替换，取值必须等于本机 DSDT 中 _S3 的第一个元素。
 * 本机（HONOR BRN-GXXX / RPL-P）实测 _S3 = Package(4){0x05,0,0,0}。
 */

DefinitionBlock ("", "SSDT", 2, "S-X", "SXSleep", 0x00001000)
{
    Name (_S0, Package (0x04) { __SLP_TYP__, 0x00, 0x00, 0x00 })
    Name (_S1, Package (0x04) { __SLP_TYP__, 0x00, 0x00, 0x00 })
    Name (_S2, Package (0x04) { __SLP_TYP__, 0x00, 0x00, 0x00 })
    Name (_S4, Package (0x04) { __SLP_TYP__, 0x00, 0x00, 0x00 })

    /* 版本标记：确认本次启动确实加载了 S-X 转换层 */
    Name (SXVR, 0x00001000)
}
