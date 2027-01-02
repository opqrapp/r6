#import "Profiler/Storage.h"
#import <assert.h>

extern void testLiveFrames(void);

static int rowCount(sqlite3 *db) {
    sqlite3_stmt *s = NULL;
    assert(sqlite3_prepare_v2(db, "SELECT count(*) FROM samples", -1, &s, NULL) == SQLITE_OK);
    assert(sqlite3_step(s) == SQLITE_ROW);
    int count = sqlite3_column_int(s, 0);
    assert(sqlite3_finalize(s) == SQLITE_OK);
    return count;
}

void testProfiler(void) {
    testLiveFrames();
    HGProfilerReading live;
    assert(HGReadProcessUsage(&live));
    assert(live.uptime > 0 && live.footprint && !live.heap);
    assert(HGReadProcess(&live));
    assert(live.uptime > 0 && live.time > 0 && live.heap && live.resident && live.footprint);
    NSFileManager *manager = NSFileManager.defaultManager;
    char resolved[PATH_MAX];
    assert(realpath(manager.temporaryDirectory.fileSystemRepresentation, resolved));
    NSURL *temporary = [NSURL fileURLWithFileSystemRepresentation:resolved isDirectory:YES relativeToURL:nil];
    NSURL *directory = [temporary URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([manager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:nil]);
    NSURL *file = [directory URLByAppendingPathComponent:@"Profiler.sqlite"];
    const double now = 1700000000;
    const double lifetime = 72 * 3600;
    sqlite3 *db = HGOpenHistory(file, now);
    assert(db && !rowCount(db));
    HGProfilerReading first = {.uptime = 10, .time = now - 10, .counters = {.sent = 40, .received = 10}};
    HGProfilerReading second = {.uptime = 15, .cpuSeconds = 10, .time = now - 5,
        .footprint = 100, .resident = 300, .heap = 50, .counters = {.sent = 50, .received = 14, .editor = 10}};
    HGProfilerReading last = {.uptime = 20, .cpuSeconds = 11, .time = now,
        .footprint = 200, .resident = 200, .heap = 90, .counters = {.sent = 52, .received = 27, .editor = 4}};
    assert(HGCPUPercent(first, first) < 0 && HGCPUPercent(second, first) < 0);
    assert(HGCPUPercent(first, second) == 200 && HGCPUPercent(second, last) == 20);
    assert(!HGWriteInterval(db, first, first));
    assert(HGWriteInterval(db, first, second));
    assert(HGWriteInterval(db, second, last));
    assert(sqlite3_close(db) == SQLITE_OK);

    db = HGOpenHistory(file, now);
    assert(db && rowCount(db) == 2);
    NSData *recent = HGReadHistory(db, HGProfilerFiveMinutes, 5, now, now);
    assert(recent.length == 60 * sizeof(HGProfilerBucket));
    const HGProfilerBucket *buckets = recent.bytes;
    assert(!buckets[57].count && buckets[58].count == 1 && buckets[59].count == 1);
    assert(buckets[58].sent == 10 && buckets[59].received == 13);
    const uint64_t intervals[] = {1, 2, 3, 5};
    for (NSUInteger i = 0; i < sizeof(intervals) / sizeof(*intervals); i++) {
        uint64_t seconds = intervals[i];
        NSData *data = HGReadHistory(db, HGProfilerFiveMinutes, seconds, now, now);
        NSUInteger count = 300 / seconds;
        assert(data.length == count * sizeof(HGProfilerBucket));
        const HGProfilerBucket *bars = data.bytes;
        assert(bars[count - 1].cpu == 20 && bars[count - 1].sent == 2);
        assert(bars[count - 1 - 5 / seconds].cpu == 200);
        if (seconds == 1) assert(!bars[count - 2].count);
    }
    assert(!HGReadHistory(db, HGProfilerFiveMinutes, 0, now, now));
    NSData *hour = HGReadHistory(db, HGProfilerOneHour, 5, now, now);
    assert(hour.length == HGProfilerBucketCount * sizeof(HGProfilerBucket));
    HGProfilerBucket combined = ((const HGProfilerBucket *)hour.bytes)[HGProfilerBucketCount - 1];
    assert(combined.count == 2 && combined.elapsed == 10 && combined.cpu == 110 && combined.cpuMax == 200);
    assert(combined.footprint == 150 && combined.footprintMax == 200);
    assert(combined.resident == 250 && combined.residentMax == 300);
    assert(combined.heap == 70 && combined.heapMax == 90 && combined.editor == 7 && combined.editorMax == 10);
    assert(combined.sent == 12 && combined.received == 17);
    NSData *past = HGReadHistory(db, HGProfilerOneDay, 5, now - 5, now);
    assert(past && ((const HGProfilerBucket *)past.bytes)[HGProfilerBucketCount - 1].count == 1);
    NSData *expired = HGReadHistory(db, HGProfilerThreeDays, 5, now, now + lifetime);
    assert(expired && ((const HGProfilerBucket *)expired.bytes)[HGProfilerBucketCount - 1].count == 0);

    HGProfilerReading next = last;
    next.time++;
    next.uptime++;
    next.counters.sent += 7;
    assert(HGWriteInterval(db, last, next));
    NSData *fine = HGReadHistory(db, HGProfilerFiveMinutes, 1, next.time, next.time);
    const HGProfilerBucket *separate = fine.bytes;
    assert(separate[298].sent == 2 && separate[299].sent == 7);
    NSData *coarse = HGReadHistory(db, HGProfilerFiveMinutes, 2, next.time, next.time);
    assert(((const HGProfilerBucket *)coarse.bytes)[149].sent == 9);

    HGProfilerReading restart = {.uptime = 45, .cpuSeconds = 19, .time = now + lifetime - 5};
    assert(HGWriteInterval(db, next, restart));
    assert(rowCount(db) == 3);
    NSData *reset = HGReadHistory(db, HGProfilerFiveMinutes, 5, restart.time, restart.time);
    assert(reset && ((const HGProfilerBucket *)reset.bytes)[59].sent == 0);
    assert(sqlite3_close(db) == SQLITE_OK);
    db = HGOpenHistory(file, restart.time + lifetime);
    assert(db && !rowCount(db));
    assert(sqlite3_close(db) == SQLITE_OK);
    assert([manager removeItemAtURL:directory error:nil]);
}
