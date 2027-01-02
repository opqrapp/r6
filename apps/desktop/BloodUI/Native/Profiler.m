#import "Profiler/Storage.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <sys/resource.h>

// Only persisted history needs heap traversal and traffic counters.
BOOL HGReadProcessUsage(HGProfilerReading *reading) {
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    struct rusage usage;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) != KERN_SUCCESS ||
        count < TASK_VM_INFO_REV1_COUNT || getrusage(RUSAGE_SELF, &usage) != 0) return NO;
    *reading = (HGProfilerReading){
        .time = NSDate.date.timeIntervalSince1970,
        .uptime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9,
        .cpuSeconds = usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6 +
                      usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6,
        .footprint = vm.phys_footprint,
        .resident = vm.resident_size,
    };
    return YES;
}

BOOL HGReadProcess(HGProfilerReading *reading) {
    if (!HGReadProcessUsage(reading)) return NO;
    malloc_statistics_t heap = {0};
    malloc_zone_statistics(NULL, &heap);
    reading->heap = heap.size_in_use;
    reading->counters = HGReadProfilerCounters();
    return YES;
}

double HGCPUPercent(HGProfilerReading before, HGProfilerReading after) {
    double elapsed = after.uptime - before.uptime;
    double cpu = after.cpuSeconds - before.cpuSeconds;
    if (!(elapsed > 0) || !(cpu >= 0)) return -1;
    double percent = 100 * cpu / elapsed;
    return isfinite(percent) ? percent : -1;
}

// All mutable state belongs to the same serial queue, including shutdown.
static dispatch_source_t timer;
static dispatch_block_t refreshWindow;
static uint64_t sampleSeconds;
static const uint64_t backgroundSeconds = 5;
static sqlite3 *history;
static HGProfilerReading previous;

static dispatch_queue_t profilerQueue(void) {
    static dispatch_once_t once;
    static dispatch_queue_t queue;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("dotbeam.profiler",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

static NSURL *historyFile(void) {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if (!bundle.length) return nil;
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *support = [manager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                          appropriateForURL:nil create:YES error:nil];
    if (!support) return nil;
    NSURL *directory = [support.URLByResolvingSymlinksInPath URLByAppendingPathComponent:bundle isDirectory:YES];
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:YES
                            attributes:@{NSFilePosixPermissions: @0700} error:nil]) return nil;
    return [directory URLByAppendingPathComponent:@"Profiler.sqlite"];
}

static void collect(void) {
    HGProfilerReading current;
    if (!HGReadProcess(&current)) return;
    HGFeedbackSample(current);
    if (!history) history = HGOpenHistory(historyFile(), current.time);
    if (history && previous.uptime > 0 && !HGWriteInterval(history, previous, current)) {
        NSLog(@"Profiler write failed (%d)", sqlite3_errcode(history));
        sqlite3_close(history);
        history = NULL;
    }
    previous = current;
}

static void scheduleSamples(uint64_t seconds) {
    if (sampleSeconds == seconds) return;
    sampleSeconds = seconds;
    const uint64_t interval = seconds * NSEC_PER_SEC;
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, interval), interval, 100 * NSEC_PER_MSEC);
}

void HGSetProfilerRefresh(uint64_t seconds, dispatch_block_t refresh) {
    dispatch_async(profilerQueue(), ^{
        if (!timer) return;
        refreshWindow = refresh;
        scheduleSamples(refresh && seconds > 0 && seconds <= backgroundSeconds ? seconds : backgroundSeconds);
    });
}

void HGStartProfiler(void) {
    dispatch_async(profilerQueue(), ^{
        if (timer) return;
        collect();
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, profilerQueue());
        scheduleSamples(backgroundSeconds);
        dispatch_source_set_event_handler(timer, ^{
            @autoreleasepool {
                collect();
                if (refreshWindow) dispatch_async(dispatch_get_main_queue(), refreshWindow);
            }
        });
        dispatch_resume(timer);
    });
}

void HGStopProfiler(void) {
    dispatch_sync(profilerQueue(), ^{
        if (!timer) return;
        dispatch_source_cancel(timer);
        timer = nil;
        refreshWindow = nil;
        sampleSeconds = 0;
        collect();
        sqlite3_close(history);
        history = NULL;
        previous = (HGProfilerReading){0};
    });
}

void HGQueryProfiler(HGProfilerRange range, NSTimeInterval end,
                     void (^completion)(NSData *, NSTimeInterval)) {
    dispatch_async(profilerQueue(), ^{
        double now = NSDate.date.timeIntervalSince1970;
        double until = end == 0 ? now : end;
        // Keep the edges on whole seconds so query latency cannot shift older samples between bars.
        if (end == 0 && range == HGProfilerFiveMinutes) until = ceil(now);
        NSData *result = HGReadHistory(history, range, sampleSeconds, until, now);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result, until); });
    });
}
