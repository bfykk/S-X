/*
 * S-X.kext  —  S0ix / 现代待机 平台上把睡眠统一到 S3 的运行时守卫 + 识别器
 *
 * 分工（别误解）：
 *   真正的"睡眠态 -> S3"转换发生在 ACPI 层（ACPI/SSDT-SX.dsl + ACPI/patches.plist），
 *   由 OpenCore 在内核启动前注入。kext 拿不到那个时间点，也改不了已解析的命名空间。
 *
 *   本 kext 负责它的那一半：
 *     1. 运行时真正读 ACPI 表，把所有睡眠态 _S0.._S5 的 SLP_TYP 枚举出来
 *     2. 校验转换层是否生效（_S0/_S1/_S2/_S4 的 SLP_TYP 是否都等于 _S3）
 *     3. 把睡眠态表 + FADT 关键字段写进内核日志与 IORegistry
 *     4. -sxoff 启动参数可临时关掉守卫
 *
 * 不依赖 Lilu。
 */

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOTimerEventSource.h>
#include <IOKit/acpi/IOACPIPlatformDevice.h>
#include <libkern/libkern.h>
#include <libkern/c++/OSData.h>
#include <libkern/c++/OSContainers.h>
#include <pexpert/pexpert.h>

#define SX_VERSION      "1.1.0"
#define SX_BUNDLE_ID    "com.sx.SX"

#define SX_LOG(fmt, ...)  IOLog("S-X: " fmt "\n", ##__VA_ARGS__)

#define SX_MAX_TRIES    15
#define SX_INTERVAL_MS  2000

static const UInt8 kSleepNames[6][4] = {
    { '_', 'S', '0', '_' },
    { '_', 'S', '1', '_' },
    { '_', 'S', '2', '_' },
    { '_', 'S', '3', '_' },
    { '_', 'S', '4', '_' },
    { '_', 'S', '5', '_' },
};

class SXDriver : public IOService
{
    OSDeclareDefaultStructors(SXDriver)

public:
    bool        init(OSDictionary *dictionary = nullptr) override;
    void        free() override;
    bool        start(IOService *provider) override;
    void        stop(IOService *provider) override;

    static void timerFired(OSObject *owner, IOTimerEventSource *sender);

private:
    void                  scan();
    IOACPIPlatformDevice *findACPIDevice();
    void                  retryOrGiveUp(const char *why);

    IOWorkLoop *          fWorkLoop = nullptr;
    IOTimerEventSource *  fTimer    = nullptr;
    bool                  fEnabled  = true;
    bool                  fBootArgOff = false;
    int                   fTries    = 0;
    bool                  fDone     = false;
};

OSDefineMetaClassAndStructors(SXDriver, IOService)

/* ---------------- AML 字节级扫描 ---------------- */

static bool sxFindPackage(const UInt8 *buf, UInt32 len, const UInt8 *name4, UInt8 *typ)
{
    for (UInt32 i = 0; i + 11 < len; i++) {
        if (buf[i] != 0x08)                                   /* NameOp */
            continue;
        if (memcmp(buf + i + 1, name4, 4) != 0)
            continue;
        if (buf[i + 5] != 0x12)                               /* PackageOp */
            continue;

        UInt32 off = i + 6;
        UInt8  lead = buf[off];
        UInt32 nbytes = lead >> 6;
        off += (nbytes == 0) ? 1 : (1 + nbytes);
        if (off + 2 >= len)
            continue;

        UInt8 count = buf[off];
        off += 1;
        if (count < 1)
            continue;

        UInt8 op = buf[off];
        if (op == 0x0A && off + 1 < len) { *typ = buf[off + 1]; return true; }
        if (op == 0x0B && off + 2 < len) { *typ = buf[off + 2]; return true; }
        if (op == 0x00)                  { *typ = 0;            return true; }
        if (op == 0x01)                  { *typ = 1;            return true; }
    }
    return false;
}

static bool sxContains(const UInt8 *buf, UInt32 len, const char *s)
{
    UInt32 n = (UInt32)strlen(s);
    if (n == 0 || n > len)
        return false;
    for (UInt32 i = 0; i + n <= len; i++) {
        if (memcmp(buf + i, s, n) == 0)
            return true;
    }
    return false;
}

/* ---------------- 生命周期 ---------------- */

bool SXDriver::init(OSDictionary *dictionary)
{
    if (!IOService::init(dictionary))
        return false;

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

    setProperty("S-X-Version", SX_VERSION);
    setProperty("S-X-Target", "S3");
    setProperty("S-X-Enabled", fEnabled);

    if (!fEnabled) {
        SX_LOG("-sxoff: 守卫已关闭，不做枚举");
        registerService();
        return true;
    }

    fWorkLoop = IOWorkLoop::workLoop();
    if (!fWorkLoop) {
        SX_LOG("拿不到 workloop，枚举取消");
        registerService();
        return true;
    }

    fTimer = IOTimerEventSource::timerEventSource(this, &SXDriver::timerFired);
    if (!fTimer || fWorkLoop->addEventSource(fTimer) != kIOReturnSuccess) {
        SX_LOG("定时器创建失败，枚举取消");
        if (fTimer) { fTimer->release(); fTimer = nullptr; }
        fWorkLoop->release();
        fWorkLoop = nullptr;
        registerService();
        return true;
    }

    /* ACPI 命名空间在启动早期还没完全就绪，延迟 2 秒开始，失败重试 */
    fTimer->setTimeoutMS(SX_INTERVAL_MS);

    registerService();
    return true;
}

void SXDriver::stop(IOService *prov)
{
    if (fTimer) {
        fTimer->cancelTimeout();
        if (fWorkLoop)
            fWorkLoop->removeEventSource(fTimer);
        fTimer->release();
        fTimer = nullptr;
    }
    if (fWorkLoop) {
        fWorkLoop->release();
        fWorkLoop = nullptr;
    }
    IOService::stop(prov);
}

void SXDriver::timerFired(OSObject *owner, IOTimerEventSource *sender)
{
    SXDriver *me = OSDynamicCast(SXDriver, owner);
    if (me && !me->fDone)
        me->scan();
}

IOACPIPlatformDevice *SXDriver::findACPIDevice()
{
    OSDictionary *matching = IOService::serviceMatching("IOACPIPlatformDevice");
    if (!matching)
        return nullptr;

    OSIterator *it = IOService::getMatchingServices(matching);
    matching->release();
    if (!it)
        return nullptr;

    IOACPIPlatformDevice *dev = nullptr;
    OSObject *obj;
    while ((obj = it->getNextObject())) {
        dev = OSDynamicCast(IOACPIPlatformDevice, obj);
        if (dev)
            break;
    }
    it->release();
    return dev;
}

void SXDriver::retryOrGiveUp(const char *why)
{
    fTries++;
    if (fTries < SX_MAX_TRIES) {
        SX_LOG("%s，第 %d 次重试", why, fTries);
        if (fTimer)
            fTimer->setTimeoutMS(SX_INTERVAL_MS);
        return;
    }
    SX_LOG("%s，重试 %d 次失败，放弃枚举", why, fTries);
    fDone = true;
}

void SXDriver::scan()
{
    IOACPIPlatformDevice *dev = findACPIDevice();
    if (!dev) {
        retryOrGiveUp("ACPI 设备未就绪");
        return;
    }

    const OSData *dsdt = dev->getACPITableData("DSDT", 0);
    if (!dsdt || !dsdt->getBytesNoCopy() || dsdt->getLength() < 64) {
        retryOrGiveUp("DSDT 读取失败");
        return;
    }

    const UInt8 *buf = (const UInt8 *)dsdt->getBytesNoCopy();
    UInt32       len = (UInt32)dsdt->getLength();

    UInt8 typ[6];
    bool  have[6];
    char  map[160];
    int   pos = 0;

    map[0] = 0;
    for (int i = 0; i < 6; i++) {
        typ[i]  = 0;
        have[i] = sxFindPackage(buf, len, kSleepNames[i], &typ[i]);

        char key[16];
        snprintf(key, sizeof(key), "S-X-S%d", i);
        if (have[i]) {
            setProperty(key, typ[i], 32);
            pos += snprintf(map + pos, sizeof(map) - pos, "S%d=0x%02X ", i, typ[i]);
        } else {
            setProperty(key, "absent");
            pos += snprintf(map + pos, sizeof(map) - pos, "S%d=- ", i);
        }
    }

    if (map[0])
        setProperty("S-X-SleepMap", map);

    SX_LOG("ACPI 睡眠态: %s", map);

    /* 转换是否生效：S0/S1/S2/S4 的 SLP_TYP 必须都等于 S3 */
    bool converted = have[3];
    if (converted) {
        for (int i = 0; i < 5; i++) {
            if (i == 3)
                continue;
            if (have[i] && typ[i] != typ[3])
                converted = false;
        }
    }
    setProperty("S-X-Converted", converted);
    setProperty("S-X-Renamed", (sxContains(buf, len, "XS0_") && sxContains(buf, len, "XS4_")));
    setProperty("S-X-SSDTLoaded", sxContains(buf, len, "SXVR"));

    if (converted)
        SX_LOG("转换层生效: 所有睡眠态 -> S3 (SLP_TYP=0x%02X)", typ[3]);
    else
        SX_LOG("转换层未生效: SLP_TYP 不一致，检查 ACPI->Patch 是否启用");

    /* FADT：PM1_CNT 是否有效、bit21 现代待机标志 */
    const OSData *facp = dev->getACPITableData("FACP", 0);
    if (facp && facp->getBytesNoCopy() && facp->getLength() >= 116) {
        const UInt8 *f = (const UInt8 *)facp->getBytesNoCopy();
        UInt32 pm1aCnt = *(const UInt32 *)(f + 0x40);
        UInt8  cntLen  = f[0x59];
        UInt32 flags   = *(const UInt32 *)(f + 112);

        setProperty("S-X-PM1A-CNT-BLK", pm1aCnt, 32);
        setProperty("S-X-PM1-CNT-LEN", cntLen, 32);
        setProperty("S-X-FADT-Flags", flags, 32);
        setProperty("S-X-S0ix-Declared", (flags & (1U << 21)) != 0);

        SX_LOG("FADT: PM1a_CNT=0x%04X CNT_LEN=%u flags=0x%08X S0ix声明=%s",
               pm1aCnt, cntLen, flags, (flags & (1U << 21)) ? "yes" : "no");
    } else {
        SX_LOG("FADT 读取失败");
    }

    fDone = true;
    if (fTimer)
        fTimer->cancelTimeout();
}
