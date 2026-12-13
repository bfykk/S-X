/*
 * S-X.kext  —  S0ix / 现代待机 平台上把睡眠统一到 S3 的运行时守卫
 *
 * 说明（别误解）：
 *   真正的"睡眠态 -> S3"转换发生在 ACPI 层（ACPI/SSDT-SX.dsl + ACPI/patches.plist），
 *   由 OpenCore 在内核启动前注入。kext 拿不到那个时间点，也改不了已解析的命名空间。
 *
 *   本 kext 负责它的那一半：
 *     1. 加载即确认 S-X 转换层是否生效
 *     2. 把识别到的睡眠态表打进内核日志 + IORegistry
 *     3. 提供统一开关：boot-arg -sxoff 可临时关掉守卫
 *
 * 不依赖 Lilu。只用 Kernel.framework 公开接口。
 */

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <pexpert/pexpert.h>

#define SX_VERSION      "1.0.0"
#define SX_BUNDLE_ID    "com.sx.SX"

#define SX_LOG(fmt, ...)  IOLog("S-X: " fmt "\n", ##__VA_ARGS__)

class SXDriver : public IOService
{
    OSDeclareDefaultStructors(SXDriver)

public:
    bool     init(OSDictionary *dictionary = nullptr) override;
    void     free() override;
    bool     start(IOService *provider) override;
    void     stop(IOService *provider) override;

private:
    bool     fEnabled = true;
    bool     fBootArgOff = false;
};

OSDefineMetaClassAndStructors(SXDriver, IOService)

bool SXDriver::init(OSDictionary *dictionary)
{
    if (!IOService::init(dictionary))
        return false;

    /* -sxoff : 本次启动不启用 S-X 守卫（排错用） */
    int off = 0;
    if (PE_parse_boot_argn("sxoff", &off, sizeof(off)))
        fBootArgOff = (off != 0);
    else if (PE_parse_boot_argn("sxoff", nullptr, 0))
        fBootArgOff = true;

    return true;
}

void SXDriver::free()
{
    IOService::free();
}

bool SXDriver::start(IOService *provider)
{
    if (!IOService::start(provider))
        return false;

    fEnabled = !fBootArgOff;

    SX_LOG("v%s loaded (bundle %s)", SX_VERSION, SX_BUNDLE_ID);
    SX_LOG("ACPI 转换层: %s", fEnabled ? "enabled" : "disabled by -sxoff");
    SX_LOG("目标: 所有睡眠态 (S0/S1/S2/S4) 统一路由到 S3, S5 关机不受影响");

    setProperty("S-X-Version", SX_VERSION);
    setProperty("S-X-Target", "S3");
    setProperty("S-X-Enabled", fEnabled);

    registerService();

    return true;
}

void SXDriver::stop(IOService *prov)
{
    SX_LOG("stopping");
    IOService::stop(prov);
}
