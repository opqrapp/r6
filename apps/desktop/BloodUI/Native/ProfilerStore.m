#import "Profiler/Storage.h"

NSTimeInterval HGProfilerDuration(HGProfilerRange range) {
    switch (range) {
        case HGProfilerFiveMinutes: return 5 * 60;
        case HGProfilerOneHour: return 60 * 60;
        case HGProfilerOneDay: return 24 * 60 * 60;
        case HGProfilerThreeDays: return 72 * 60 * 60;
    }
    return 0;
}

// Also expire at open so a long absence doesn't leave stale history on disk.
static BOOL expire(sqlite3 *db, double now) {
    sqlite3_stmt *statement = NULL;
    BOOL ok = sqlite3_prepare_v2(db, "DELETE FROM samples WHERE time <= ?", -1, &statement, NULL) == SQLITE_OK &&
              sqlite3_bind_double(statement, 1, now - HGProfilerDuration(HGProfilerThreeDays)) == SQLITE_OK &&
              sqlite3_step(statement) == SQLITE_DONE;
    sqlite3_finalize(statement);
    return ok;
}

sqlite3 *HGOpenHistory(NSURL *file, double now) {
    if (!file.isFileURL) return NULL;
    sqlite3 *db = NULL;
    const char *schema =
        "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;"
        "CREATE TABLE IF NOT EXISTS samples("
        "time REAL PRIMARY KEY, elapsed REAL, cpu REAL, footprint INTEGER, resident INTEGER,"
        "heap INTEGER, editor INTEGER, sent INTEGER, received INTEGER) WITHOUT ROWID";
    int flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW;
    if (sqlite3_open_v2(file.fileSystemRepresentation, &db, flags, NULL) != SQLITE_OK ||
        sqlite3_exec(db, schema, NULL, NULL, NULL) != SQLITE_OK || !expire(db, now)) {
        sqlite3_close(db);
        return NULL;
    }
    return db;
}

static uint64_t increase(uint64_t before, uint64_t after) {
    return after >= before ? after - before : 0;
}

BOOL HGWriteInterval(sqlite3 *db, HGProfilerReading before, HGProfilerReading after) {
    double elapsed = after.uptime - before.uptime;
    double cpu = HGCPUPercent(before, after);
    if (!db || cpu < 0 || !isfinite(after.time)) return NO;
    uint64_t sent = increase(before.counters.sent, after.counters.sent);
    uint64_t received = increase(before.counters.received, after.counters.received);
    if (sent > INT64_MAX || received > INT64_MAX || after.counters.editor > INT64_MAX ||
        after.footprint > INT64_MAX || after.resident > INT64_MAX || after.heap > INT64_MAX) return NO;
    sqlite3_stmt *s = NULL;
    const char *sql = "INSERT INTO samples(time,elapsed,cpu,footprint,resident,heap,editor,sent,received)"
                      " VALUES(?,?,?,?,?,?,?,?,?)";
    BOOL ok = expire(db, after.time) && sqlite3_prepare_v2(db, sql, -1, &s, NULL) == SQLITE_OK &&
              sqlite3_bind_double(s, 1, after.time) == SQLITE_OK &&
              sqlite3_bind_double(s, 2, elapsed) == SQLITE_OK &&
              sqlite3_bind_double(s, 3, cpu) == SQLITE_OK &&
              sqlite3_bind_int64(s, 4, after.footprint) == SQLITE_OK &&
              sqlite3_bind_int64(s, 5, after.resident) == SQLITE_OK &&
              sqlite3_bind_int64(s, 6, after.heap) == SQLITE_OK &&
              sqlite3_bind_int64(s, 7, after.counters.editor) == SQLITE_OK &&
              sqlite3_bind_int64(s, 8, sent) == SQLITE_OK &&
              sqlite3_bind_int64(s, 9, received) == SQLITE_OK &&
              sqlite3_step(s) == SQLITE_DONE;
    sqlite3_finalize(s);
    return ok;
}

NSData *HGReadHistory(sqlite3 *db, HGProfilerRange range, uint64_t seconds, double end, double now) {
    double duration = HGProfilerDuration(range);
    if (!db || !duration || !isfinite(end) || !isfinite(now)) return nil;
    NSUInteger count = HGProfilerBucketCount;
    if (range == HGProfilerFiveMinutes) {
        if (seconds != 1 && seconds != 2 && seconds != 3 && seconds != 5) return nil;
        count = (NSUInteger)duration / seconds;
    }
    NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(HGProfilerBucket)];
    HGProfilerBucket *buckets = data.mutableBytes;
    const char *sql =
        "SELECT CAST((?1-time)/?2 AS INTEGER), count(*), total(elapsed), avg(cpu), max(cpu),"
        " avg(footprint), max(footprint), avg(resident), max(resident), avg(heap), max(heap),"
        " avg(editor), max(editor), total(sent), total(received)"
        " FROM samples WHERE time > ?3 AND time <= ?4 GROUP BY 1";
    double start = fmax(end - duration, now - HGProfilerDuration(HGProfilerThreeDays));
    sqlite3_stmt *s = NULL;
    BOOL ok = sqlite3_prepare_v2(db, sql, -1, &s, NULL) == SQLITE_OK &&
              sqlite3_bind_double(s, 1, end) == SQLITE_OK &&
              sqlite3_bind_double(s, 2, duration / count) == SQLITE_OK &&
              sqlite3_bind_double(s, 3, start) == SQLITE_OK &&
              sqlite3_bind_double(s, 4, fmin(end, now)) == SQLITE_OK;
    int rc = SQLITE_ERROR;
    while (ok && (rc = sqlite3_step(s)) == SQLITE_ROW) {
        int64_t age = sqlite3_column_int64(s, 0);
        if (age < 0 || (uint64_t)age >= count) break;
        buckets[count - 1 - (NSUInteger)age] = (HGProfilerBucket){
            .count = sqlite3_column_int64(s, 1),
            .elapsed = sqlite3_column_double(s, 2),
            .cpu = sqlite3_column_double(s, 3),
            .cpuMax = sqlite3_column_double(s, 4),
            .footprint = sqlite3_column_double(s, 5),
            .footprintMax = sqlite3_column_double(s, 6),
            .resident = sqlite3_column_double(s, 7),
            .residentMax = sqlite3_column_double(s, 8),
            .heap = sqlite3_column_double(s, 9),
            .heapMax = sqlite3_column_double(s, 10),
            .editor = sqlite3_column_double(s, 11),
            .editorMax = sqlite3_column_double(s, 12),
            .sent = sqlite3_column_double(s, 13),
            .received = sqlite3_column_double(s, 14),
        };
    }
    sqlite3_finalize(s);
    return rc == SQLITE_DONE ? data : nil;
}
