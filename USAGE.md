# S-X 使用说明

适用于 **S0ix / 现代待机** 平台的 OpenCore 黑苹果：把 S0 / S1 / S2 / S4 全部路由到 S3。

两个组件必须一起装，缺一不生效：

| 组件 | 位置 | 作用 |
|---|---|---|
| `SSDT-SX.aml` | `EFI/OC/ACPI/` | 真正的睡眠态转换（内核启动前注入） |
| `patches.plist` 里的 4 条 | `config.plist → ACPI → Patch` | 把固件 `_S0/_S1/_S2/_S4` 改名，给 SSDT 让位 |
| `S-X.kext` | `EFI/OC/Kexts/` | 运行时枚举 `_S0.._S5`、校验转换是否生效、打日志 |

---

## 一、安装

### 1. 放文件

```
EFI/OC/ACPI/SSDT-SX.aml
EFI/OC/Kexts/S-X.kext
```

### 2. config.plist → ACPI → Add

```xml
<dict>
    <key>Comment</key><string>S-X sleep router</string>
    <key>Enabled</key><true/>
    <key>Path</key><string>SSDT-SX.aml</string>
</dict>
```

### 3. config.plist → ACPI → Patch

把 `patches.plist` 里的 4 条 Rename 原样粘进数组（`_S0_→XS0_`、`_S1_→XS1_`、`_S2_→XS2_`、`_S4_→XS4_`，`TableSignature` 已限死 DSDT）。

第 5 条（清 FADT bit21）默认 `Enabled=false`，**只有想让 Windows 也回 S3 时才开**，开了会影响 Windows 的现代待机。

### 4. config.plist → Kernel → Add

```xml
<dict>
    <key>BundlePath</key><string>S-X.kext</string>
    <key>Comment</key><string>S-X</string>
    <key>Enabled</key><true/>
    <key>ExecutablePath</key><string>Contents/MacOS/S-X</string>
    <key>PlistPath</key><string>Contents/Info.plist</string>
</dict>
```

### 5. 签名

`Misc → Security → SecureBootModel` 若为 `Default`，未签名 kext 会加载失败，改成 `Disabled`。

### 6. 重启

**顺序不能反**：必须先 Rename 掉固件的 `_S0/_S1/_S2/_S4`，SSDT 里的同名 `Name` 才不撞车；撞了是 `AE_ALREADY_EXISTS`，转换层直接失效（`S-X-Converted` 会是 `No`）。

---

## 二、验证

kext 加载后约 2 秒开始枚举（ACPI 命名空间要等就绪），最多重试 15 次 × 2 秒。

### 一键采集（推荐）

睡眠前：

```bash
sudo -v; { echo "== phase=before =="; sw_vers; sysctl -n hw.model; kmutil showloaded | grep -i com.sx.sx; ioreg -lw0 | grep -i '"S-X'; log show --last 30m --predicate 'eventMessage CONTAINS "S-X"' --style compact | tail -40; pmset -g; pmset -g log | grep -iE "Sleep|Wake|DarkWake" | tail -60; pmset -g assertions | sed -n '1,40p'; } > ~/Desktop/sx-before.txt 2>&1
```

睡一下：

```bash
sudo pmset sleepnow; sleep 40
```

唤醒后再采一次：

```bash
sudo -v; { echo "== phase=after =="; date; ioreg -lw0 | grep -i '"S-X'; log show --last 40m --predicate 'eventMessage CONTAINS "S-X"' --style compact | tail -40; pmset -g log | grep -iE "Sleep|Wake|DarkWake" | tail -80; log show --last 2h --predicate 'eventMessage CONTAINS "Wake reason"' --style compact | tail -20; pmset -g assertions | sed -n '1,40p'; } > ~/Desktop/sx-after.txt 2>&1
```

也可以直接用仓库里的 `tools/sx-verify.sh`：

```bash
sudo bash sx-verify.sh before
sudo pmset sleepnow; sleep 40
sudo bash sx-verify.sh after
```

### 看哪些值

```bash
ioreg -lw0 | grep -i '"S-X'
```

| 属性 | 含义 |
|---|---|
| `S-X-SleepMap` | 六个睡眠态的 SLP_TYP 一览，如 `S0=0x05 S1=0x05 S2=0x05 S3=0x05 S4=0x05 S5=0x00` |
| `S-X-Converted` | **`Yes` = 转换生效**（S0/S1/S2/S4 的 SLP_TYP 都等于 S3） |
| `S-X-Renamed` | DSDT 里出现 `XS0_`/`XS4_`，确认 ACPI Patch 打上了 |
| `S-X-SSDTLoaded` | SSDT-SX 的 `SXVR` 标记在表里，确认 aml 被加载 |
| `S-X-PM1A-CNT-BLK` / `S-X-PM1-CNT-LEN` | FADT 的 PM1 控制块与长度，S3 入口是否可写 |
| `S-X-S0ix-Declared` | 固件是否声明了现代待机（bit21） |

睡眠质量：

```bash
pmset -g log | grep -iE "Sleep|Wake|DarkWake" | tail -40
```

- `Sleep` 到 `Wake` 间隔几秒内 → 秒醒，问题在 `_PRW` 唤醒声明
- 能睡几分钟以上且唤醒正常 → S3 生效

唤醒源：

```bash
log show --last 2h --predicate 'eventMessage CONTAINS "Wake reason"' --style compact | tail -20
```

---

## 三、排错

| 现象 | 原因 | 处理 |
|---|---|---|
| `ioreg` 里没有任何 `S-X` 属性 | kext 没加载 | `kmutil showloaded \| grep com.sx.sx`；查 `Kernel → Add`、`SecureBootModel=Disabled` |
| `S-X-Enabled = No` | 启动参数带了 `-sxoff` | 去掉 `-sxoff` |
| `S-X-Converted = No` | 转换没生效 | 先看 `S-X-Renamed`：`No` → ACPI Patch 没启用；再看 `S-X-SSDTLoaded`：`No` → aml 没加载 |
| `S-X-S3 = absent` | 固件没有 `_S3` | 别用本方案，硬写 SLP_TYP 会睡死；找 BIOS 的 S3 / Modern Standby 开关 |
| `S-X-PM1-CNT-LEN = 0` | FADT 里 PM1 控制块无效 | S3 无法进入，平台不支持传统睡眠 |
| 睡了立刻醒 | `_PRW` 唤醒声明（本机 62 处） | 需要做 `_PRW` 白名单，不要盲改 |
| 睡了不醒 / 黑屏 | 显卡唤醒恢复失败 | 核显 framebuffer / `hibernatemode`，与本方案无关 |

临时关掉守卫：启动参数加 `-sxoff`。

---

## 四、卸载

1. `config.plist` 里删掉 `ACPI → Add` 的 `SSDT-SX.aml`、`ACPI → Patch` 的 4 条 Rename、`Kernel → Add` 的 `S-X.kext`。
2. `EFI/OC/ACPI/SSDT-SX.aml`、`EFI/OC/Kexts/S-X.kext` 删除。
3. 重启。

只删 kext 不删 SSDT 不会崩，但转换层仍然生效；只删 SSDT 不删 Rename 会让固件的 `_S0/_S1/_S2/_S4` 消失，**必须一起删**。

---

## 五、自己编译

```bash
make ssdt SLP_TYP=0x05    # 需要 iasl: brew install acpica
make kext                 # 需要 Xcode
make dist                 # -> dist/S-X.zip
```

`SLP_TYP` 必须等于本机 DSDT 中 `_S3` 的第一个元素。先测出来：

```bash
python3 tools/gen_ssdt.py --dsdt DSDT.bin --table
```
