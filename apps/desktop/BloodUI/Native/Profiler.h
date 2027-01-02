#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, HGProfilerRange) {
    HGProfilerFiveMinutes,
    HGProfilerOneHour,
    HGProfilerOneDay,
    HGProfilerThreeDays,
};

enum { HGProfilerBucketCount = 120, HGProfilerMaxBuckets = 300 };

// count tracks process samples. CPU is percent of one core, memory is bytes.
// elapsed (awake seconds), sent and received (HTTP bytes) are totals.
typedef struct {
    uint64_t count;
    double elapsed, cpu, cpuMax, footprint, footprintMax, resident, residentMax;
    double heap, heapMax, editor, editorMax, sent, received;
    // Independent one-second sample counts. Render and GPU times are milliseconds.
    uint64_t fpsCount, renderCount, gpuCount;
    double fps, fpsMax, render, renderMax, gpu, gpuMax;
} HGProfilerBucket;

void HGStartProfiler(void);
void HGStopProfiler(void);
// A nil callback restores background sampling. Refresh runs on the main queue.
void HGSetProfilerRefresh(uint64_t seconds, dispatch_block_t refresh);
NSTimeInterval HGProfilerDuration(HGProfilerRange range);

// Unix seconds, end == 0 follows now. Main-queue completion receives nil on error
// or one bucket per interval (five minutes) / 120 longer-range buckets in chronological order, (start, end].
void HGQueryProfiler(HGProfilerRange range, NSTimeInterval end,
                     void (^completion)(NSData *buckets, NSTimeInterval end));
