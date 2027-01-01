#pragma once
#import "Profiler.h"
#import "ProfilerCounters.h"
#import <sqlite3.h>

typedef struct {
    double time, uptime, cpuSeconds;
    uint64_t footprint, resident, heap;
    HGProfilerCounters counters;
} HGProfilerReading;

BOOL HGReadProcess(HGProfilerReading *reading);
sqlite3 *HGOpenHistory(NSURL *file, double now);
BOOL HGWriteInterval(sqlite3 *db, HGProfilerReading before, HGProfilerReading after);
NSData *HGReadHistory(sqlite3 *db, HGProfilerRange range, double end, double now);
