#import "PageSync.h"
#include <string.h>
#include <uuid/uuid.h>

typedef struct { char value[37]; } Version;
typedef struct {
    sqlite3 *db;
    sqlite3_stmt *next, *parent, *remember, *advance;
    int64_t limit;
    Version identity;
    int64_t base;
} Replica;

static BOOL failSync(NSError **error, int code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"dotbeam.pagesync" code:code
                                       userInfo:@{ NSLocalizedDescriptionKey: message }];
    return NO;
}

static BOOL getVersion(sqlite3_stmt *row, int column, BOOL allowEmpty, Version *result) {
    if (sqlite3_column_type(row, column) != SQLITE_TEXT) return NO;
    const char *value = (const char *)sqlite3_column_text(row, column);
    if (!value) return NO;
    int size = sqlite3_column_bytes(row, column);
    if (size == 0 && allowEmpty) {
        *result = (Version){0};
        return YES;
    }
    uuid_t uuid;
    if (size != 36 || uuid_parse(value, uuid) != 0) return NO;
    uuid_unparse_upper(uuid, result->value);
    return memcmp(result->value, value, 36) == 0;
}

static BOOL prepareReplica(Replica *replica) {
    sqlite3 *db = replica->db;
    sqlite3_stmt *info = NULL;
    if (sqlite3_prepare_v2(db, "SELECT identity,base FROM page_info", -1, &info, NULL) != SQLITE_OK) return NO;
    BOOL valid = sqlite3_step(info) == SQLITE_ROW && getVersion(info, 0, NO, &replica->identity)
                 && sqlite3_column_type(info, 1) == SQLITE_INTEGER;
    if (valid) replica->base = sqlite3_column_int64(info, 1);
    valid = valid && replica->base > 0 && sqlite3_step(info) == SQLITE_DONE;
    sqlite3_finalize(info);
    if (!valid) return NO;
    replica->limit = 1 + (replica->base - 1) / 256;
    return sqlite3_prepare_v2(db, "SELECT page,version FROM changes WHERE page>=? ORDER BY page LIMIT 1",
                              -1, &replica->next, NULL) == SQLITE_OK
        && sqlite3_prepare_v2(db, "SELECT parent FROM history WHERE version=? AND page=?",
                              -1, &replica->parent, NULL) == SQLITE_OK
        && sqlite3_prepare_v2(db, "INSERT INTO history(version,parent,page) VALUES(?,?,?)",
                              -1, &replica->remember, NULL) == SQLITE_OK
        && sqlite3_prepare_v2(db, "INSERT INTO changes(page,version) VALUES(?,?) "
                              "ON CONFLICT(page) DO UPDATE SET version=excluded.version",
                              -1, &replica->advance, NULL) == SQLITE_OK;
}

static void finishReplica(Replica *replica) {
    sqlite3_finalize(replica->next);
    sqlite3_finalize(replica->parent);
    sqlite3_finalize(replica->remember);
    sqlite3_finalize(replica->advance);
}

// Restart after each key so neither connection mutates a table with a live cursor.
static BOOL nextPage(Replica *replica, int64_t from, int64_t *key, Version *version) {
    sqlite3_stmt *stmt = replica->next;
    if (sqlite3_bind_int64(stmt, 1, from) != SQLITE_OK) return NO;
    int rc = sqlite3_step(stmt);
    BOOL ok = rc == SQLITE_DONE;
    *key = replica->limit;
    if (rc == SQLITE_ROW) {
        *key = sqlite3_column_int64(stmt, 0);
        ok = sqlite3_column_type(stmt, 0) == SQLITE_INTEGER && *key >= from && *key >= 0
             && *key < replica->limit && getVersion(stmt, 1, NO, version);
    }
    return sqlite3_reset(stmt) == SQLITE_OK && ok;
}

static int parentOf(Replica *source, int64_t page, Version current, Version *parent) {
    sqlite3_stmt *stmt = source->parent;
    if (sqlite3_bind_text(stmt, 1, current.value, -1, SQLITE_TRANSIENT) != SQLITE_OK ||
        sqlite3_bind_int64(stmt, 2, page) != SQLITE_OK) return SQLITE_ERROR;
    int rc = sqlite3_step(stmt);
    if (rc == SQLITE_ROW && (!getVersion(stmt, 0, YES, parent) || sqlite3_step(stmt) != SQLITE_DONE)) {
        rc = SQLITE_ERROR;
    }
    return sqlite3_reset(stmt) == SQLITE_OK ? rc : SQLITE_ERROR;
}

static BOOL remember(Replica *target, int64_t page, Version current, Version parent) {
    sqlite3_stmt *stmt = target->remember;
    return sqlite3_bind_text(stmt, 1, current.value, -1, SQLITE_TRANSIENT) == SQLITE_OK
        && sqlite3_bind_text(stmt, 2, parent.value, -1, SQLITE_TRANSIENT) == SQLITE_OK
        && sqlite3_bind_int64(stmt, 3, page) == SQLITE_OK
        && sqlite3_step(stmt) == SQLITE_DONE && sqlite3_reset(stmt) == SQLITE_OK
        && sqlite3_changes(target->db) == 1;
}

static BOOL forwardPage(Replica *source, Replica *target, int64_t page,
                        Version head, Version previous, BOOL write, NSError **error) {
    // Brent's cycle check keeps history walks bounded in memory even for malformed files.
    Version current = head, checkpoint = head;
    uint64_t power = 1, distance = 0;
    while (strcmp(current.value, previous.value) != 0) {
        Version parent;
        if (!current.value[0] || parentOf(source, page, current, &parent) != SQLITE_ROW) return NO;
        if (write && !remember(target, page, current, parent)) return NO;
        current = parent;
        if (!strcmp(current.value, checkpoint.value)) return NO;
        if (++distance == power) {
            checkpoint = current;
            distance = 0;
            if (power > UINT64_MAX / 2) return NO;
            power *= 2;
        }
    }
    if (!write) return YES;
    if (!R6ApplyPage(target->db, source->db, page, error)) return NO;
    sqlite3_stmt *stmt = target->advance;
    return sqlite3_bind_int64(stmt, 1, page) == SQLITE_OK
        && sqlite3_bind_text(stmt, 2, head.value, -1, SQLITE_TRANSIENT) == SQLITE_OK
        && sqlite3_step(stmt) == SQLITE_DONE && sqlite3_reset(stmt) == SQLITE_OK
        && sqlite3_changes(target->db) == 1;
}

static BOOL comparePage(Replica *a, Replica *b, int64_t page,
                        Version left, Version right, BOOL write, NSError **error) {
    if (!strcmp(left.value, right.value)) return YES;
    Version unused;
    int local = right.value[0] ? parentOf(a, page, right, &unused) : SQLITE_ROW;
    int remote = left.value[0] ? parentOf(b, page, left, &unused) : SQLITE_ROW;
    if (local == SQLITE_ROW && remote == SQLITE_DONE) {
        return forwardPage(a, b, page, left, right, write, error);
    }
    if (remote == SQLITE_ROW && local == SQLITE_DONE) {
        return forwardPage(b, a, page, right, left, write, error);
    }
    if (local != SQLITE_DONE || remote != SQLITE_DONE) return NO;
    return failSync(error, 409, @"같은 구간을 양쪽에서 수정했습니다. 두 파일의 변경 내용을 모두 보존했습니다.");
}

static BOOL merge(Replica *a, Replica *b, BOOL write, NSError **error) {
    int64_t from = INT64_MIN;
    while (from < a->limit) {
        int64_t ia, ib;
        Version left = {0}, right = {0};
        if (!nextPage(a, from, &ia, &left) || !nextPage(b, from, &ib, &right)) return NO;
        int64_t page = MIN(ia, ib);
        if (page == a->limit) break;
        if (ia != page) left = (Version){0};
        if (ib != page) right = (Version){0};
        NSError *problem = nil;
        BOOL ok;
        @autoreleasepool {
            ok = comparePage(a, b, page, left, right, write, &problem);
        }
        if (!ok) {
            if (error) *error = problem;
            return NO;
        }
        from = page + 1;
    }
    return YES;
}

BOOL R6SyncPages(sqlite3 *local, sqlite3 *peer, NSError **error) {
    if (!local || !peer || local == peer || !sqlite3_get_autocommit(local) || !sqlite3_get_autocommit(peer)) {
        return failSync(error, 2, @"동기화할 다른 사본을 선택하세요.");
    }
    Replica a = { .db = local }, b = { .db = peer };
    NSError *problem = nil;
    BOOL ok = sqlite3_exec(local, "BEGIN IMMEDIATE", NULL, NULL, NULL) == SQLITE_OK
           && sqlite3_exec(peer, "BEGIN IMMEDIATE", NULL, NULL, NULL) == SQLITE_OK
           && prepareReplica(&a) && prepareReplica(&b);
    if (ok && (a.base != b.base || strcmp(a.identity.value, b.identity.value))) {
        ok = failSync(&problem, 3, @"같은 문서에서 만든 동기화 사본을 선택하세요.");
    }
    if (ok) ok = merge(&a, &b, NO, &problem) && merge(&a, &b, YES, &problem);
    finishReplica(&a);
    finishReplica(&b);
    // The files commit separately. Each accepted change is a complete fast-forward,
    // so a failed second commit is safe to retry without replaying the first.
    if (ok) ok = sqlite3_exec(local, "COMMIT", NULL, NULL, NULL) == SQLITE_OK;
    if (ok && sqlite3_exec(peer, "COMMIT", NULL, NULL, NULL) != SQLITE_OK) {
        ok = failSync(&problem, 4, @"현재 파일에 변경을 받았지만 사본에 저장하지 못했습니다. 다시 동기화하세요.");
    }
    if (!sqlite3_get_autocommit(peer)) sqlite3_exec(peer, "ROLLBACK", NULL, NULL, NULL);
    if (!sqlite3_get_autocommit(local)) sqlite3_exec(local, "ROLLBACK", NULL, NULL, NULL);
    if (!ok && !problem) return failSync(error, 5, @"동기화할 수 없습니다. 문서 상태와 파일 접근 권한을 확인하세요.");
    if (!ok && error) *error = problem;
    return ok;
}
