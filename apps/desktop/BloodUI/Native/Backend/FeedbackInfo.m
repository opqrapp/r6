#import <AppKit/AppKit.h>
#ifndef R6_BLOOD_UNIT
#import "Profiler/Storage.h"
#import <Carbon/Carbon.h>
#import <mach/mach.h>
#import <sys/sysctl.h>

// One extra timer reading covers jitter at the start of the rolling window.
typedef struct {
    HGProfilerReading reading;
    host_cpu_load_info_data_t load;
    bool hasLoad;
} FeedbackSample;

enum { Intervals = 6, Seconds = 5, Samples = Intervals + 2 };
static FeedbackSample samples[Samples];

static FeedbackSample sample(HGProfilerReading reading) {
    FeedbackSample s = { .reading = reading };
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    mach_port_t host = mach_host_self();
    s.hasLoad = host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&s.load, &count) == KERN_SUCCESS;
    mach_port_deallocate(mach_task_self(), host);
    return s;
}

void HGFeedbackSample(HGProfilerReading reading) {
    FeedbackSample next = sample(reading);
    @synchronized(NSProcessInfo.processInfo) {
        memmove(samples + 1, samples, sizeof(samples) - sizeof(next));
        samples[0] = next;
    }
}

static NSString *systemName(const char *key) {
    char name[128] = {0};
    size_t length = sizeof(name);
    if (sysctlbyname(key, name, &length, NULL, 0) || !length || length > sizeof(name) ||
        name[length - 1] != 0) return @"—";
    return [NSString stringWithUTF8String:name] ?: @"—";
}

static NSString *pressure(void) {
    int level = 0;
    size_t length = sizeof(level);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, NULL, 0)) return @"—";
    switch (level) {
        case DISPATCH_MEMORYPRESSURE_NORMAL: return @"정상";
        case DISPATCH_MEMORYPRESSURE_WARN: return @"주의";
        case DISPATCH_MEMORYPRESSURE_CRITICAL: return @"위험";
        default: return @"—";
    }
}

static NSString *systemMemory(void) {
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    mach_port_t host = mach_host_self();
    bool ok = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) == KERN_SUCCESS;
    mach_port_deallocate(mach_task_self(), host);
    if (!ok) return @"—";
    double pages = (double)vm.internal_page_count + vm.wire_count + vm.compressor_page_count - vm.purgeable_count;
    return [NSString stringWithFormat:@"%.1f GB", MAX(0, pages) * vm_page_size / 1073741824.0];
}

static NSString *machineCPU(FeedbackSample earlier, FeedbackSample now) {
    if (!earlier.hasLoad || !now.hasLoad) return @"—";
    uint64_t total = 0, idle = 0;
    for (int i = 0; i < CPU_STATE_MAX; i++) {
        // Mach CPU ticks are unsigned counters, so a wrap is a valid delta.
        uint32_t delta = now.load.cpu_ticks[i] - earlier.load.cpu_ticks[i];
        total += delta;
        if (i == CPU_STATE_IDLE) idle = delta;
    }
    return total ? [NSString stringWithFormat:@"%.0f%%", 100.0 * (total - idle) / total] : @"—";
}

static NSString *processCPU(HGProfilerReading earlier, HGProfilerReading now) {
    double span = now.uptime - earlier.uptime;
    double cpu = HGCPUPercent(earlier, now);
    if (earlier.uptime <= 0 || span < 0.05 || span > 32 || cpu < 0) return @"—";
    return [NSString stringWithFormat:@"%.1f%%", cpu];
}

// Round each cumulative boundary once so adjacent rows share the same byte.
static uint64_t trafficAt(uint64_t start, uint64_t end, double fraction) {
    uint64_t delta = end - start;
    double part = round(delta * fraction);
    return part >= (double)delta ? end : start + (uint64_t)part;
}

static HGProfilerReading boundary(HGProfilerReading start, HGProfilerReading end, double uptime) {
    double fraction = (uptime - start.uptime) / (end.uptime - start.uptime);
    // Memory gauges use the nearest observation, not an interpolated value.
    HGProfilerReading result = fraction < 0.5 ? start : end;
    result.uptime = uptime;
    result.cpuSeconds = start.cpuSeconds + (end.cpuSeconds - start.cpuSeconds) * fraction;
    result.counters.sent = trafficAt(start.counters.sent, end.counters.sent, fraction);
    result.counters.received = trafficAt(start.counters.received, end.counters.received, fraction);
    return result;
}

static bool windowReadings(HGProfilerReading points[Intervals + 1], const FeedbackSample recent[Samples],
                           HGProfilerReading now) {
    points[Intervals] = now;
    HGProfilerReading end = now;
    int next = Intervals - 1;
    for (int i = 0; i < Samples; i++) {
        HGProfilerReading start = recent[i].reading;
        double span = end.uptime - start.uptime;
        double wall = end.time - start.time;
        if (start.uptime <= 0 || !(span >= 0 && span <= Seconds + 1) || !(wall >= 0 && wall <= Seconds + 1) ||
            fabs((now.time - start.time) - (now.uptime - start.uptime)) > 1 ||
            !isfinite(start.cpuSeconds) || !(end.cpuSeconds >= start.cpuSeconds) ||
            end.counters.sent < start.counters.sent || end.counters.received < start.counters.received) return false;
        if (i > 0) {
            double elapsed = recent[0].reading.uptime - start.uptime;
            if (span < Seconds - 1 || fabs(elapsed - i * Seconds) > 1) return false;
        }
        // The user can open feedback at the same instant as the last timer tick.
        if (!span) continue;
        while (start.uptime <= now.uptime - (Intervals - next) * Seconds) {
            double target = now.uptime - (Intervals - next) * Seconds;
            points[next] = boundary(start, end, target);
            if (next == 0) return true;
            next--;
        }
        end = start;
    }
    return false;
}

static void history(NSMutableDictionary *info, const FeedbackSample recent[Samples], HGProfilerReading now) {
    HGProfilerReading points[Intervals + 1];
    if (!windowReadings(points, recent, now)) return;
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:Intervals];
    double peak = 0, largest = 0, sum = 0, totalCPU = 0;
    for (int i = 1; i <= Intervals; i++) {
        HGProfilerReading start = points[i - 1], end = points[i];
        double cpu = HGCPUPercent(start, end);
        if (cpu < 0 || end.counters.sent < start.counters.sent || end.counters.received < start.counters.received) return;
        [rows addObject:@{
            @"endMs": @(i * Seconds * 1000), @"cpuPercent": @(cpu),
            @"footprintBytes": @(end.footprint), @"residentBytes": @(end.resident),
            @"heapBytes": @(end.heap), @"editorBytes": @(end.counters.editor),
            @"sentBytes": @(end.counters.sent - start.counters.sent),
            @"receivedBytes": @(end.counters.received - start.counters.received)
        }];
        totalCPU += cpu;
        peak = MAX(peak, cpu);
        largest = MAX(largest, end.footprint);
        sum += end.footprint;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:rows options:0 error:nil];
    if (!data.length || data.length > 4096) return;
    info[@"performance"] = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    info[@"history"] = [NSString stringWithFormat:@"CPU(1코어) 평균 %.1f%% · 최고 %.1f%% · 메모리 평균 %.0f MB · 최고 %.0f MB",
                         totalCPU / Intervals, peak, sum / Intervals / 1048576, largest / 1048576];
}

void HGFeedbackLoad(NSMutableDictionary *info, HGProfilerReading reading) {
    FeedbackSample recent[Samples];
    @synchronized(NSProcessInfo.processInfo) { memcpy(recent, samples, sizeof(recent)); }
    FeedbackSample now = sample(reading);
    FeedbackSample before = recent[reading.uptime - recent[0].reading.uptime < 0.2 ? 1 : 0];
    if (reading.time - before.reading.time > 10 || reading.time < before.reading.time) before = (FeedbackSample){0};
    info[@"system"] = [NSString stringWithFormat:@"CPU %@ · %@ · 압력 %@", machineCPU(before, now), systemMemory(), pressure()];
    info[@"process"] = [NSString stringWithFormat:@"CPU %@ (1코어 기준) · %.0f MB",
                        processCPU(before.reading, reading), reading.footprint / 1048576.0];
    history(info, recent, reading);
}

// Only the primary language, never the keyboard vendor or a user-defined name.
static NSString *inputLanguage(void) {
    TISInputSourceRef source = TISCopyCurrentKeyboardInputSource();
    if (!source) return @"—";
    NSArray *languages = (__bridge NSArray *)TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages);
    NSString *language = [languages isKindOfClass:NSArray.class] ? languages.firstObject : nil;
    CFRelease(source);
    if (![language isKindOfClass:NSString.class]) return @"—";
    NSString *code = [[language componentsSeparatedByString:@"-"] firstObject];
    if (code.length < 2 || code.length > 3 || ![NSLocale.ISOLanguageCodes containsObject:code]) return @"—";
    return code;
}

static void deviceInfo(NSMutableDictionary *info) {
    NSBundle *bundle = NSBundle.mainBundle;
    info[@"app"] = [NSString stringWithFormat:@"%@ (%@)",
        [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"—",
        [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"—"];
    if ([bundle.bundleIdentifier isEqualToString:@"com.opqrapp.r6.prod"]) {
        BOOL beta = [NSUserDefaults.standardUserDefaults boolForKey:@"r6.updates.includesBeta"];
        info[@"app"] = [info[@"app"] stringByAppendingString:beta ? @" · 업데이트 베타 포함" : @" · 업데이트 정식"];
    }
    NSProcessInfo *process = NSProcessInfo.processInfo;
    NSOperatingSystemVersion os = process.operatingSystemVersion;
    info[@"device"] = [NSString stringWithFormat:@"macOS %ld.%ld.%ld · %@ · %@ · %.0f GB",
        os.majorVersion, os.minorVersion, os.patchVersion, systemName("hw.model"),
        systemName("machdep.cpu.brand_string"), process.physicalMemory / 1073741824.0];
    NSScreen *screen = NSApp.keyWindow.screen ?: NSScreen.mainScreen;
    NSSize window = NSApp.keyWindow.contentView.bounds.size;
    if (screen) info[@"display"] = [NSString stringWithFormat:@"%.0f×%.0f pt · %.1f× · 창 %.0f×%.0f pt · 입력 %@",
        screen.frame.size.width, screen.frame.size.height, screen.backingScaleFactor,
        window.width, window.height, inputLanguage()];
}
#endif

size_t dp_feedback_info(uint8_t *out, size_t size) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
#ifndef R6_BLOOD_UNIT
    deviceInfo(info);
    HGProfilerReading reading;
    if (HGReadProcess(&reading)) HGFeedbackLoad(info, reading);
#endif
    NSData *data = [NSJSONSerialization dataWithJSONObject:info options:0 error:nil];
    if (data.length && data.length <= size) memcpy(out, data.bytes, data.length);
    return data.length;
}
