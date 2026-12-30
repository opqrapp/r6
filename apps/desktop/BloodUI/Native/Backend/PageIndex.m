#import "PageIndex.h"
#include <sys/stat.h>

BOOL R6PageError(NSError **error, NSString *reason) {
    if (error) *error = [NSError errorWithDomain:@"R6Pages" code:1
                                        userInfo:@{NSLocalizedDescriptionKey:reason}];
    return NO;
}

sqlite3_stmt *R6Prepare(sqlite3 *db, const char *sql) {
    sqlite3_stmt *s = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK) return NULL;
    return s;
}

BOOL R6ReadIndex(sqlite3 *db, R6Index *index) {
    sqlite3_stmt *s = R6Prepare(db, "SELECT base,total,generation,EXISTS(SELECT 1 FROM weights)"
                                   " FROM page_info CROSS JOIN manifest");
    if (!s) return NO;
    BOOL ok = sqlite3_step(s) == SQLITE_ROW;
    if (ok) {
        *index = (R6Index){sqlite3_column_int64(s, 0), sqlite3_column_int64(s, 1),
                           sqlite3_column_int64(s, 2), sqlite3_column_int(s, 3) != 0};
        ok = index->base > 0 && index->base <= INT64_MAX / 4 &&
             index->total > 0 && index->total <= INT64_MAX / 4 && index->generation >= 0 &&
             (index->variable || index->total == index->base) && sqlite3_step(s) == SQLITE_DONE;
    }
    sqlite3_finalize(s);
    return ok;
}

// Cache at most 16 KiB of changed counts. Beyond that, keep using
// indexed lookups on disk instead of growing a per-document row map.
typedef struct { int64_t node, delta; } Weight;
NSData *R6SparseWeights(sqlite3 *db) {
    sqlite3_stmt *s = R6Prepare(db, "SELECT node,delta FROM weights ORDER BY node LIMIT 1025");
    if (!s) return nil;
    NSMutableData *cache = [NSMutableData data];
    int step;
    while ((step = sqlite3_step(s)) == SQLITE_ROW) {
        Weight w = { sqlite3_column_int64(s, 0), sqlite3_column_int64(s, 1) };
        [cache appendBytes:&w length:sizeof(w)];
    }
    sqlite3_finalize(s);
    return step == SQLITE_DONE && cache.length <= 1024 * sizeof(Weight) ? cache : nil;
}

static int64_t lookup(NSData *cache, int64_t key) {
    const Weight *items = cache.bytes;
    NSUInteger lo = 0, hi = cache.length / sizeof(*items);
    while (lo < hi) {
        NSUInteger mid = lo + (hi - lo) / 2;
        if (items[mid].node == key) return items[mid].delta;
        if (items[mid].node < key) lo = mid + 1;
        else hi = mid;
    }
    return 0;
}

BOOL R6Locate(sqlite3 *db, R6Index index, NSData *cache, int64_t row, int64_t *page, int64_t *first) {
    if (row < 1 || row > index.total) return NO;
    if (!index.variable) {
        *page = (row - 1) / 256;
        *first = *page * 256 + 1;
        return YES;
    }
    int64_t pages = (index.base + 255) / 256;
    int64_t skipped = 0, rows = 0, stride = 1;
    while (stride <= pages / 2) stride *= 2;
    sqlite3_stmt *s = cache ? NULL : R6Prepare(db, "SELECT delta FROM weights WHERE node=?");
    if (!cache && !s) return NO;
    BOOL ok = YES;
    for (; stride && ok; stride /= 2) {
        int64_t end = skipped + stride;
        if (end > pages) continue;
        int64_t delta = 0;
        if (cache) delta = lookup(cache, end);
        else {
            if (sqlite3_bind_int64(s, 1, end) != SQLITE_OK) { ok = NO; break; }
            int rc = sqlite3_step(s);
            if (rc == SQLITE_ROW) delta = sqlite3_column_int64(s, 0);
            ok = (rc == SQLITE_ROW || rc == SQLITE_DONE) && sqlite3_reset(s) == SQLITE_OK;
        }
        int64_t length = MIN(index.base, end * 256) - skipped * 256;
        ok = ok && delta >= -length && delta <= index.total - length;
        if (ok && rows + length + delta < row) {
            skipped = end;
            rows += length + delta;
        }
    }
    sqlite3_finalize(s);
    *page = skipped;
    *first = rows + 1;
    return ok && skipped < pages;
}

BOOL R6Adjust(sqlite3 *db, R6Index index, int64_t page, int64_t delta) {
    if (index.generation == INT64_MAX || index.total + delta < 1 || index.total + delta > INT64_MAX / 4)
        return NO;
    if (delta) {
        sqlite3_stmt *s = R6Prepare(db, "INSERT INTO weights(node,delta) VALUES(?,?) "
                                        "ON CONFLICT(node) DO UPDATE SET delta=delta+excluded.delta");
        if (!s) return NO;
        sqlite3_stmt *prune = R6Prepare(db, "DELETE FROM weights WHERE node=? AND delta=0");
        BOOL ok = prune != NULL;
        for (int64_t i = page + 1; i <= (index.base + 255) / 256 && ok; i += i & -i) {
            ok = sqlite3_bind_int64(s, 1, i) == SQLITE_OK && sqlite3_bind_int64(s, 2, delta) == SQLITE_OK &&
                 sqlite3_step(s) == SQLITE_DONE && sqlite3_reset(s) == SQLITE_OK &&
                 sqlite3_bind_int64(prune, 1, i) == SQLITE_OK && sqlite3_step(prune) == SQLITE_DONE &&
                 sqlite3_reset(prune) == SQLITE_OK;
        }
        sqlite3_finalize(prune);
        sqlite3_finalize(s);
        if (!ok) return NO;
        s = R6Prepare(db, "UPDATE manifest SET total=?");
        if (!s) return NO;
        ok = sqlite3_bind_int64(s, 1, index.total + delta) == SQLITE_OK &&
             sqlite3_step(s) == SQLITE_DONE && sqlite3_changes(db) == 1;
        sqlite3_finalize(s);
        if (!ok) return NO;
    }
    return sqlite3_exec(db, "UPDATE page_info SET generation=generation+1", NULL,NULL,NULL) == SQLITE_OK &&
           sqlite3_changes(db) == 1;
}

// Initialize the immutable base count and document identity before the
// first replica is made. No scan of existing pages is necessary.
static BOOL bootstrap(sqlite3 *db, BOOL initialize) {
    sqlite3_stmt *s = R6Prepare(db, "SELECT total FROM manifest");
    if (!s) return NO;
    BOOL ok = sqlite3_step(s) == SQLITE_ROW && sqlite3_column_type(s, 0) == SQLITE_INTEGER;
    int64_t total = ok ? sqlite3_column_int64(s, 0) : 0;
    ok = ok && total > 0 && total <= INT64_MAX / 4 && sqlite3_step(s) == SQLITE_DONE;
    sqlite3_finalize(s);
    if (!ok) return NO;
    s = R6Prepare(db, "SELECT id,prefix,body FROM pages ORDER BY id DESC LIMIT 1");
    if (!s) return NO;
    int64_t last = sqlite3_step(s) == SQLITE_ROW ? sqlite3_column_int64(s, 0) : -1;
    sqlite3_finalize(s);
    R6Index index;
    if (R6ReadIndex(db, &index)) return last == (index.base - 1) / 256;
    if (!initialize || last != (total - 1) / 256) return NO;
    const char *ddl =
        "CREATE TABLE page_info(identity TEXT NOT NULL,base INTEGER NOT NULL,generation INTEGER NOT NULL);"
        "CREATE TABLE weights(node INTEGER PRIMARY KEY,delta INTEGER NOT NULL);"
        "CREATE TABLE changes(page INTEGER PRIMARY KEY,version TEXT NOT NULL);"
        "CREATE TABLE history(version TEXT PRIMARY KEY,parent TEXT NOT NULL,page INTEGER NOT NULL);";
    if (sqlite3_exec(db, ddl, NULL, NULL, NULL) != SQLITE_OK) return NO;
    s = R6Prepare(db, "INSERT INTO page_info VALUES(?,?,0)");
    if (!s) return NO;
    ok = sqlite3_bind_text(s, 1, NSUUID.UUID.UUIDString.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK &&
         sqlite3_bind_int64(s, 2, total) == SQLITE_OK && sqlite3_step(s) == SQLITE_DONE;
    sqlite3_finalize(s);
    return ok;
}

sqlite3 *R6OpenStore(NSURL *url, BOOL initialize, NSError **error) {
    sqlite3 *db = NULL;
    struct stat info;
    char resolved[PATH_MAX];
    if (!url.isFileURL || !realpath(url.URLByDeletingLastPathComponent.fileSystemRepresentation, resolved)) {
        R6PageError(error, @"파일 위치를 확인하세요.");
        return NULL;
    }
    NSURL *parent = [NSURL fileURLWithFileSystemRepresentation:resolved isDirectory:YES relativeToURL:nil];
    NSURL *file = [parent URLByAppendingPathComponent:url.lastPathComponent];
    const char *path = url.isFileURL ? file.fileSystemRepresentation : NULL;
    if (!path || lstat(path, &info) || !S_ISREG(info.st_mode) || info.st_nlink != 1 ||
        sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        R6PageError(error, @"읽고 쓸 수 있는 일반 파일을 선택하세요.");
        return NULL;
    }
    sqlite3_busy_timeout(db, 750);
    // Map only the first 32 MiB for hot SQLite index pages.
    sqlite3_exec(db, "PRAGMA mmap_size=33554432", NULL, NULL, NULL);
    sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 8 << 20);
    sqlite3_db_config(db, SQLITE_DBCONFIG_DEFENSIVE, 1, NULL);
    sqlite3_db_config(db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, NULL);
    sqlite3_stmt *schema = R6Prepare(db, "SELECT 1 FROM sqlite_schema WHERE type IN ('trigger','view') "
                                        "OR sql LIKE 'CREATE VIRTUAL TABLE%' LIMIT 1");
    BOOL safe = schema && sqlite3_step(schema) == SQLITE_DONE;
    sqlite3_finalize(schema);
    if (!safe || sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK ||
        !bootstrap(db, initialize) || sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) != SQLITE_OK) {
        sqlite3_close(db);
        R6PageError(error, @"대용량 문서 형식과 쓰기 권한을 확인하세요.");
        return NULL;
    }
    return db;
}
