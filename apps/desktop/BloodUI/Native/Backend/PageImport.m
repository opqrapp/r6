#import "R6Pages.h"
#import "PageIndex.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

enum { BlockLimit = 4 << 20 };

// Remove only a prefix shared by all rows, at a UTF-8 scalar boundary.
// Recompute after edits so that text with a changed prefix can round-trip.
BOOL R6WriteBlock(sqlite3_stmt *stmt, int64_t page, const uint8_t *data, size_t n) {
    if (n > BlockLimit || (n && !data)) return NO;
    if (!n) data = (const uint8_t *)"";
    const uint8_t *end = data + n;
    const uint8_t *next = memchr(data, '\n', n);
    size_t common = next ? (size_t)(next - data) : 0;
    while (next && common) {
        const uint8_t *line = next + 1;
        next = memchr(line, '\n', end - line);
        size_t limit = MIN((size_t)((next ?: end) - line), common);
        size_t i = 0;
        while (i < limit && data[i] == line[i]) i++;
        common = i;
    }
    while (common && (data[common] & 0xc0) == 0x80) common--;
    const uint8_t *body = data;
    size_t length = n;
    uint8_t *packed = NULL;
    if (common) {
        packed = malloc(n);
        if (!packed) return NO;
        length = 0;
        for (const uint8_t *line = data; line < end;) {
            const uint8_t *suffix = line + common;
            next = memchr(suffix, '\n', end - suffix);
            const uint8_t *stop = next ? next + 1 : end;
            memcpy(packed + length, suffix, stop - suffix);
            length += stop - suffix;
            line = stop;
        }
        body = packed;
    }
    BOOL ok = sqlite3_bind_text(stmt, 1, (const char *)data, (int)common, SQLITE_TRANSIENT) == SQLITE_OK &&
              sqlite3_bind_text(stmt, 2, (const char *)body, (int)length, SQLITE_TRANSIENT) == SQLITE_OK &&
              sqlite3_bind_int64(stmt, 3, page) == SQLITE_OK && sqlite3_step(stmt) == SQLITE_DONE;
    free(packed);
    return sqlite3_reset(stmt) == SQLITE_OK && ok;
}

static BOOL validImport(const uint8_t *bytes, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        uint8_t c = bytes[i];
        if ((c < 32 && c != '\n' && c != '\t') || c == 127 ||
            (c == 194 && i + 1 < n && bytes[i+1] < 160) ||
            (c == 226 && i + 2 < n && bytes[i+1] == 128 && (bytes[i+2] >> 1) == 84)) return NO;
    }
    return [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] != nil;
}

// Fixed input and block buffers bound memory even for files with no LF.
static BOOL streamText(FILE *source, sqlite3 *db, uint8_t *block, sqlite3_stmt *stmt) {
    uint8_t buffer[65536];
    size_t n = 0, read;
    int64_t rows = 0;
    BOOL pending = NO;
    while ((read = fread(buffer, 1, sizeof(buffer), source))) {
        const uint8_t *p = buffer, *end = p + read;
        while (p < end) {
            const uint8_t *lf = memchr(p, '\n', end - p);
            size_t part = (lf ?: end) - p;
            if (n + part > BlockLimit + 1) return NO;
            memcpy(block + n, p, part);
            n += part;
            pending = YES;
            if (!lf) break;
            if (n && block[n-1] == '\r') --n;
            if (n > BlockLimit) return NO;
            ++rows;
            pending = NO;
            if (rows % 256) block[n++] = '\n';
            else {
                @autoreleasepool {
                    if (!validImport(block, n) || !R6WriteBlock(stmt, rows/256 - 1, block, n)) return NO;
                }
                n = 0;
                if (rows % (256 * 4096) == 0 && sqlite3_exec(db,"COMMIT;BEGIN",NULL,NULL,NULL) != SQLITE_OK)
                    return NO;
            }
            p = lf + 1;
        }
    }
    if (ferror(source)) return NO;
    if (!pending && n) n--;
    if (pending) rows++;
    if (!rows || n > BlockLimit) return NO;
    if ((pending || rows % 256) && (!validImport(block, n) || !R6WriteBlock(stmt, (rows-1)/256, block, n)))
        return NO;
    sqlite3_stmt *finish = R6Prepare(db, "INSERT INTO manifest VALUES(?)");
    if (!finish) return NO;
    BOOL ok = sqlite3_bind_int64(finish, 1, rows) == SQLITE_OK && sqlite3_step(finish) == SQLITE_DONE;
    sqlite3_finalize(finish);
    return ok && sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) == SQLITE_OK;
}

static BOOL convert(FILE *input, NSURL *stage) {
    int fd = open(stage.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (fd < 0 || close(fd)) return NO;
    sqlite3 *db = NULL;
    const char *ddl = "BEGIN;CREATE TABLE pages(id INTEGER PRIMARY KEY,prefix TEXT NOT NULL,body TEXT NOT NULL);"
                      "CREATE TABLE manifest(total INTEGER NOT NULL);";
    BOOL ok = sqlite3_open_v2(stage.fileSystemRepresentation, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW,
                              NULL) == SQLITE_OK && sqlite3_exec(db, ddl, NULL, NULL, NULL) == SQLITE_OK;
    sqlite3_stmt *stmt = ok ? R6Prepare(db, "INSERT INTO pages(prefix,body,id) VALUES(?,?,?)") : NULL;
    uint8_t *block = malloc(BlockLimit + 1);
    ok = stmt && block && streamText(input, db, block, stmt);
    free(block);
    sqlite3_finalize(stmt);
    return sqlite3_close(db) == SQLITE_OK && ok;
}

BOOL R6ImportPages(NSURL *source, NSURL *destination, NSError **error) {
    int fd = source.isFileURL ? open(source.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) : -1;
    struct stat before;
    FILE *stream = fd >= 0 && !fstat(fd, &before) && S_ISREG(before.st_mode) && before.st_nlink == 1
                   ? fdopen(fd, "rb") : NULL;
    if (!stream) {
        if (fd >= 0) close(fd);
        return R6PageError(error, @"읽을 수 있는 일반 텍스트 파일을 선택하세요.");
    }
    BOOL ok = R6PublishPages(destination, ^BOOL(NSURL *stage) {
        struct stat after;
        return convert(stream, stage) && !fstat(fd, &after) && before.st_size == after.st_size &&
               before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec &&
               before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec;
    });
    fclose(stream);
    return ok || R6PageError(error, @"새 파일 이름과 원본을 확인하세요. UTF-8 평문과 256행당 최대 4 MiB를 지원합니다.");
}
