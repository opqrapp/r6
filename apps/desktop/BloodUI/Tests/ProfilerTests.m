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

static void testFeedbackLoad(void) {
    HGProfilerReading frame = {.time = 500, .uptime = 100, .footprint = 1048576};
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    for (int i = 0; i <= 6; i++) {
        frame.time += 5;
        frame.uptime += 5;
        frame.cpuSeconds += i == 6 ? 7 : 1;
        frame.footprint = (i == 6 ? 7 : 1) * 1048576;
        frame.resident = 200 + i;
        frame.heap = 90 + i;
        frame.counters = (HGProfilerCounters){ .editor = 70 + i, .sent = 100 + i * i, .received = 500 + i };
        HGFeedbackSample(frame);
        HGFeedbackLoad(info, frame);
        if (i < 6) assert(!info[@"history"] && !info[@"performance"]);
    }
    assert([info[@"history"] containsString:@"평균 40.0% · 최고 140.0%"]);
    assert([info[@"history"] containsString:@"평균 2 MB · 최고 7 MB"]);
    assert([info[@"process"] containsString:@"140.0%"]);
    assert([info[@"system"] containsString:@"압력"]);
    NSData *data = [info[@"performance"] dataUsingEncoding:NSUTF8StringEncoding];
    assert(data.length && data.length <= 4096);
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert(rows.count == 6);
    for (int i = 1; i <= 6; i++) {
        NSDictionary *expected = @{
            @"endMs": @(5000 * i), @"cpuPercent": @(i == 6 ? 140 : 20),
            @"footprintBytes": @((i == 6 ? 7 : 1) * 1048576), @"residentBytes": @(200 + i),
            @"heapBytes": @(90 + i), @"editorBytes": @(70 + i),
            @"sentBytes": @(2 * i - 1), @"receivedBytes": @1
        };
        assert([rows[i - 1] isEqual:expected]);
    }
    [info removeAllObjects];
    HGProfilerReading stale = frame;
    stale.time += 120;
    HGFeedbackLoad(info, stale);
    assert(!info[@"history"] && !info[@"performance"]);
    frame.time += 5;
    frame.uptime += 5;
    frame.counters.sent = 0;
    HGFeedbackSample(frame);
    HGFeedbackLoad(info, frame);
    assert(!info[@"history"] && !info[@"performance"]);
}

static NSArray *feedbackRows(HGProfilerReading now, NSMutableDictionary *info) {
    [info removeAllObjects];
    HGFeedbackLoad(info, now);
    NSData *data = [info[@"performance"] dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) {
        assert(!info[@"history"]);
        return nil;
    }
    assert(info[@"history"] && data.length <= 4096);
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert(rows.count == 6);
    return rows;
}

static void testFeedbackWindow(void) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    HGProfilerReading frame = {0};
    for (int i = 0; i <= 6; i++) {
        frame = (HGProfilerReading){ .time = 500 + i * 5, .uptime = 100 + i * 5,
            .cpuSeconds = i == 0 ? 0 : 5, .footprint = (1 + i) * 1048576,
            .counters = {.sent = i == 0 ? 0 : 100, .received = i * 10} };
        HGFeedbackSample(frame);
    }
    HGProfilerReading now = frame;
    now.footprint = 13 * 1048576;
    now.resident = 101;
    now.heap = 102;
    now.counters.editor = 103;
    now.counters.sent += 200;
    now.counters.received += 300;
    now.cpuSeconds += 4;
    // A fresh reading wins even at the exact timer boundary.
    NSArray *aligned = feedbackRows(now, info);
    assert([aligned[5][@"footprintBytes"] intValue] == 13 * 1048576);
    assert([aligned[5][@"sentBytes"] intValue] == 200);
    assert([aligned[5][@"cpuPercent"] doubleValue] == 80);
    // At t=34 the window starts four seconds into the first interval.
    now.uptime += 4;
    now.time += 4;
    NSArray *rows = feedbackRows(now, info);
    assert([rows[0][@"cpuPercent"] doubleValue] == 20);
    assert([rows[0][@"sentBytes"] intValue] == 20);
    assert([rows[0][@"footprintBytes"] intValue] == 3 * 1048576);
    assert([rows[5][@"endMs"] intValue] == 30000);
    assert([rows[5][@"cpuPercent"] doubleValue] == 80);
    assert([rows[5][@"sentBytes"] intValue] == 200);
    assert([rows[5][@"receivedBytes"] intValue] == 302);
    assert([rows[5][@"footprintBytes"] intValue] == 13 * 1048576);
    assert([rows[5][@"residentBytes"] intValue] == 101);
    assert([rows[5][@"heapBytes"] intValue] == 102);
    assert([rows[5][@"editorBytes"] intValue] == 103);
    assert([info[@"history"] containsString:@"평균 16.7% · 최고 80.0%"]);
    assert([info[@"history"] containsString:@"평균 6 MB · 최고 13 MB"]);
    HGProfilerReading stale = now;
    stale.time += 2;
    assert(!feedbackRows(stale, info));
    stale.uptime += 2;
    assert(feedbackRows(stale, info));
    stale.time += 0.01;
    stale.uptime += 0.01;
    assert(!feedbackRows(stale, info));
}

static void testFeedbackJitter(void) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    HGProfilerReading frame = {0};
    // The last seven ticks span 29.9 s, so the left edge needs one more tick.
    for (int i = 0; i < 8; i++) {
        double offset = i * 5 - (i == 7 ? 0.1 : 0);
        frame = (HGProfilerReading){ .time = 500 + offset, .uptime = 100 + offset,
            .cpuSeconds = offset, .counters = {.sent = UINT64_MAX - 70 + i * 10} };
        HGFeedbackSample(frame);
    }
    NSArray *rows = feedbackRows(frame, info);
    assert(rows.count == 6);
    uint64_t total = 0;
    for (NSDictionary *row in rows) {
        assert(fabs([row[@"cpuPercent"] doubleValue] - 100) < 0.00001);
        total += [row[@"sentBytes"] unsignedLongLongValue];
    }
    assert(total == 60);
    frame.uptime += 7;
    frame.time += 7;
    HGFeedbackSample(frame);
    assert(!feedbackRows(frame, info));
}

static void testFrameHistory(sqlite3 *db, double now) {
    assert(!HGWriteFrameSample(db, NAN, 60, 1, 2, 3));
    assert(!HGWriteFrameSample(db, now, 60, 1, 2, INFINITY));
    assert(HGWriteFrameSample(db, now, -1, -1, -1, -1));
    assert(HGWriteFrameSample(db, now - 5, 90, -1, -1, -1));
    assert(HGWriteFrameSample(db, now - 2, 0, -1, -1, 0));
    assert(HGWriteFrameSample(db, now - 1, -1, 2, 11, 4));
    assert(HGWriteFrameSample(db, now, 60, 6, 7, -1));

    NSData *fine = HGReadHistory(db, HGProfilerFiveMinutes, 1, now, now);
    const HGProfilerBucket *bars = fine.bytes;
    assert(bars && !bars[297].count && bars[297].fpsCount == 1 && bars[297].fps == 0);
    assert(!bars[297].renderCount && bars[297].gpuCount == 1 && bars[297].gpu == 0);
    assert(!bars[298].fpsCount && bars[298].renderCount == 1 && bars[298].renderMax == 11);
    assert(bars[299].count == 1 && !bars[299].gpuCount);

    NSData *recent = HGReadHistory(db, HGProfilerFiveMinutes, 5, now, now);
    const HGProfilerBucket *buckets = recent.bytes;
    assert(buckets && buckets[58].fpsCount == 1 && buckets[58].fps == 90);
    HGProfilerBucket b = buckets[59];
    assert(b.count == 1 && b.cpu == 20 && b.sent == 2);
    assert(b.fpsCount == 2 && b.fps == 30 && b.fpsMax == 60);
    assert(b.renderCount == 2 && b.render == 4 && b.renderMax == 11);
    assert(b.gpuCount == 2 && b.gpu == 2 && b.gpuMax == 4);
}

void testProfiler(void) {
    testFeedbackLoad();
    testFeedbackWindow();
    testFeedbackJitter();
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
    // Simulate a database from before frame history was introduced.
    assert(sqlite3_exec(db, "DROP TABLE frame_samples", NULL, NULL, NULL) == SQLITE_OK);
    assert(sqlite3_close(db) == SQLITE_OK);

    db = HGOpenHistory(file, now);
    assert(db && rowCount(db) == 2);
    testFrameHistory(db, now);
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
    assert(combined.fpsCount == 3 && combined.fps == 50 && combined.fpsMax == 90);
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
    // Rewind the query clock to check deletion independently of the read cutoff.
    NSData *retained = HGReadHistory(db, HGProfilerFiveMinutes, 5, now, now);
    const HGProfilerBucket *remaining = retained.bytes;
    assert(remaining && !remaining[58].fpsCount && remaining[59].fpsCount == 2);
    NSData *reset = HGReadHistory(db, HGProfilerFiveMinutes, 5, restart.time, restart.time);
    assert(reset && ((const HGProfilerBucket *)reset.bytes)[59].sent == 0);
    assert(sqlite3_close(db) == SQLITE_OK);
    db = HGOpenHistory(file, restart.time + lifetime);
    assert(db && !rowCount(db));
    NSData *cleared = HGReadHistory(db, HGProfilerFiveMinutes, 5, now, now);
    assert(cleared && !((const HGProfilerBucket *)cleared.bytes)[59].fpsCount);
    assert(sqlite3_close(db) == SQLITE_OK);
    assert([manager removeItemAtURL:directory error:nil]);
}
