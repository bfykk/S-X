# S-X

**把 S0ix / 现代待机平台上的一切睡眠态（S0 / S1 / S2 / S4）统一路由到 S3。** 配合 OpenCore 使用。

---

## 先说清楚边界

| 层 | 谁做的 | 说明 |
|---|---|---|
| 睡眠态的**转换** | `ACPI/SSDT-SX.dsl` + `ACPI/patches.plist` | OpenCore 在内核启动前注入，是唯一能改睡眠态定义的位置 |
| 睡眠态的**识别 / 记录 / 校验** | `S-X.kext` | 运行时读 ACPI 表，把 `_S0.._S5` 的 SLP_TYP、FADT 字段打进日志和 IORegistry |

**kext 单独做不到转换**：`_S0`/`_S3` 的 `SLP_TYP` 和 FADT 字段在 `AppleACPIPlatformExpert` 启动时就被解析完，那一刻任何第三方 kext 都还没加载。所以仓库是两个组件一起装，缺一不可。

原理一句话：`\_S0`~`\_S5` 是 ACPI 命名空间里的 `Package(4){SLP_TYP, ...}`，OS 请求某个睡眠态时，就是把对应包里的 `SLP_TYP` 写进 `PM1_CNT`。把所有包的 `SLP_TYP` 都改成 S3 的值，硬件收到的就永远是 "进 S3"。

`\_S5`（关机）**不动**，改了会变成"关机等于睡眠"。

## 本机实测（HONOR BRN-GXXX / i5-13500H / RPL-P）

| 状态 | DSDT 中的对象 | SLP_TYP | 处理 |
|---|---|---|---|
| `_S0` | 存在（`Package(4){0,0,0,0}`） | 0x00 | Rename 后重定义为 S3 |
| `_S1` | 存在 | 0x00 | Rename 后重定义为 S3 |
| `_S2` | 存在 | — | Rename 后重定义为 S3 |
| `_S3` | 存在（`Package(4){5,0,0,0}`） | **0x05** | 保留原值，作为目标 |
| `_S4` | 存在 | — | Rename 后重定义为 S3 |
| `_S5` | 存在 | — | 保持关机语义 |

FADT 实测：`PM1A_CNT_BLK = 0x1804`、`PM1_CNT_LEN = 2`、`flags = 0x0020C4F5`（bit21 `LOW_POWER_S0_IDLE_CAPABLE = 1`）。PM1 控制块有效，说明 S3 入口在硬件层是真的能用的；bit21 只是 Windows 侧的声明，macOS 不看它，所以默认不打这条补丁（`patches.plist` 最后一条，默认 `Enabled=false`）。

**`_PTS` 不需要改**：本机 DSDT 里 `_PTS`（约 9KB 的 Switch）本来就带 S3 分支，macOS 睡眠时传的就是 3。硬塞一个 `_PTS` 补丁只会在固件原始逻辑上叠一层，反而容易引入新问题。真正碍事的是 `_PRW`（本机 62 处唤醒声明）——睡眠秒醒的来源，那是另一件事。

自己核查机器：

```bash
python3 tools/gen_ssdt.py --dsdt DSDT.bin --table      # 打印全部睡眠态
python3 tools/gen_ssdt.py --dsdt DSDT.bin --out build/SSDT-SX.dsl
```

## 安装

1. 把 `SSDT-SX.aml` 放进 `EFI/OC/ACPI/`，`S-X.kext` 放进 `EFI/OC/Kexts/`。
2. `config.plist → ACPI → Add` 加一条：`Path = SSDT-SX.aml`，`Enabled = true`。
3. `config.plist → ACPI → Patch` 里粘入 `ACPI/patches.plist` 的四条 Rename。
4. `config.plist → Kernel → Add` 加 `S-X.kext`，`Enabled = true`，`MinKernel/MaxKernel` 留空。
5. 重启。`Misc → Security → SecureBootModel` 若为 `Default`，未签名的 kext 需要改成 `Disabled`。

**顺序不能反**：先 Rename 掉固件的 `_S0/_S1/_S2/_S4`，SSDT 里的同名 `Name` 才不会撞车（撞了是 `AE_ALREADY_EXISTS`，转换层直接失效）。

## 验证

kext 加载后约 2 秒（ACPI 命名空间就绪）会做一次枚举，结果写进 IORegistry：

```bash
ioreg -l -w0 | grep -i "S-X"
```

| 属性 | 含义 |
|---|---|
| `S-X-Version` | 版本 |
| `S-X-Enabled` | 受 `-sxoff` 控制 |
| `S-X-SleepMap` | 六个睡眠态的 SLP_TYP 一览 |
| `S-X-S0` … `S-X-S5` | 每个睡眠态的 SLP_TYP；不存在则为 `absent` |
| `S-X-Converted` | **true = 转换生效**（S0/S1/S2/S4 的 SLP_TYP 都等于 S3） |
| `S-X-Renamed` | DSDT 里的 `XS0_`/`XS4_` 是否出现，确认 Patch 打上了 |
| `S-X-SSDTLoaded` | SSDT-SX 的 `SXVR` 标记是否在表里 |
| `S-X-PM1A-CNT-BLK` / `S-X-PM1-CNT-LEN` | FADT 的 PM1 控制块与长度 |
| `S-X-FADT-Flags` / `S-X-S0ix-Declared` | 固件是否声明了现代待机 |

内核日志：

```bash
log show --last boot --predicate 'process == "kernel"' | grep "S-X"
```

睡眠轨迹：

```bash
pmset -g log | grep -iE "sleep|wake"
```

排错时用 `-sxoff` 启动参数临时关掉 kext 守卫。

## 什么时候不要用

- 固件里**没有 `_S3`**（`gen_ssdt.py --table` 显示未定义）：硬件层没有 S3 供电时序，硬写 SLP_TYP 会睡死或不醒。先找 BIOS 的 S3 / Modern Standby 开关。
- 你依赖 **S4 休眠**（`hibernatemode 3/25`）：本方案会把 S4 变成 S3，休眠语义消失。
- EC 的 `_PTS` 里有 S0ix 专属分支的机器：可能还需要额外的 `_PTS`/`_WAK` 补丁，先看日志再动。

## 构建

```bash
make ssdt SLP_TYP=0x05    # 需要 iasl (brew install acpica)
make kext                 # 需要 Xcode
make dist                 # -> dist/S-X.zip
```

CI：push 到 `main` 自动编译并上传 artifact；打 `v*` tag（或提交信息带 `[release]`）自动发 Release，版本号读 `VERSION` 文件。编译日志会同步到 `ci-logs` 分支，方便排障。

## 已知边界

CI 保证的是：ACPI 编译通过、kext 链接通过、plist 校验通过、打包完整、Release 自动发布。**真机睡眠/唤醒行为必须你在 macOS 上跑一次并用上面的命令回收日志**，这部分无法在流水线里验证。

## License

MIT
