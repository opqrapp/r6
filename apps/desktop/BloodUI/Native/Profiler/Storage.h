#pragma once
#import "Profiler.h"
#import "ProfilerCounters.h"
#import <sqlite3.h>

typedef struct {
    double time, uptime, cpuSeconds;
    uint64_t footprint, resident, heap;
    HGProfilerCounters counters;
} HGProfilerReading;

void HGFeedbackLoad(NSMutableDictionary *info, HGProfilerReading reading);
void HGFeedbackSample(HGProfilerReading reading);
BOOL HGReadProcessUsage(HGProfilerReading *reading);
BOOL HGReadProcess(HGProfilerReading *reading);
double HGCPUPercent(HGProfilerReading before, HGProfilerReading after);
sqlite3 *HGOpenHistory(NSURL *file, double now);
BOOL HGWriteInterval(sqlite3 *db, HGProfilerReading before, HGProfilerReading after);
// -1 marks an unavailable metric. An entirely unavailable sample is a successful no-op.
BOOL HGWriteFrameSample(sqlite3 *db, double time, double fps, double render, double peak, double gpu);
NSData *HGReadHistory(sqlite3 *db, HGProfilerRange range, uint64_t seconds, double end, double now);
