#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, HGProfilerRange) {
    HGProfilerFiveMinutes,
    HGProfilerOneHour,
    HGProfilerOneDay,
    HGProfilerThreeDays,
};

enum { HGProfilerBucketCount = 120 };

// Empty buckets have count zero. CPU is percent of one core, memory is bytes.
// elapsed (awake seconds), sent and received (HTTP bytes) are totals.
typedef struct {
    uint64_t count;
    double elapsed, cpu, cpuMax, footprint, footprintMax, resident, residentMax;
    double heap, heapMax, editor, editorMax, sent, received;
} HGProfilerBucket;

void HGStartProfiler(void);
void HGStopProfiler(void);
NSTimeInterval HGProfilerDuration(HGProfilerRange range);

// Unix seconds, end == 0 follows now. Main-queue completion receives nil on error
// or 60 (five minutes) / 120 buckets in chronological order, (start, end].
void HGQueryProfiler(HGProfilerRange range, NSTimeInterval end,
                     void (^completion)(NSData *buckets, NSTimeInterval end));
