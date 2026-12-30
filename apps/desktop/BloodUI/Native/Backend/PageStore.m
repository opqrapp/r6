#import "R6Pages.h"
#import "PageIndex.h"
#import "PageSync.h"
#import "PageCodec.h"
#include <sys/stat.h>
#include <arm_neon.h>

enum { MaxBytes = 4 << 20, MaxRows = 4096 };

static BOOL validBody(const uint8_t *body, size_t length, BOOL prefix, int64_t *rows, BOOL *ascii) {
    if (!body || length > MaxBytes) return NO;
    int64_t count = 1;
    size_t i = 0;
    uint8x16_t seen = vdupq_n_u8(0);
    // Skip runs of printable ASCII. C1 and Unicode separators require
    // checking their UTF-8 lead bytes even across vector boundaries.
    while (i + 16 <= length) {
        uint8x16_t b = vld1q_u8(body + i);
        uint8x16_t lf = vceqq_u8(b, vdupq_n_u8(10));
        uint8x16_t control = vcltq_u8(b, vdupq_n_u8(32));
        uint8x16_t special = vorrq_u8(vceqq_u8(b, vdupq_n_u8(127)), vceqq_u8(b, vdupq_n_u8(194)));
        special = vorrq_u8(special, vceqq_u8(b, vdupq_n_u8(226)));
        if (vmaxvq_u8(vorrq_u8(special, vbicq_u8(control, lf)))) break;
        seen = vorrq_u8(seen, b);
        count += vaddvq_u8(vshrq_n_u8(lf, 7));
        i += 16;
    }
    uint8_t high = vmaxvq_u8(seen);
    for (; i < length; i++) {
        uint8_t c = body[i];
        high |= c;
        if (c == '\n') ++count;
        else if ((c < 32 && c != '\t') || c == 127 ||
                 (c == 194 && i + 1 < length && body[i+1] < 160) ||
                 (c == 226 && i + 2 < length && body[i+1] == 128 && (body[i+2] >> 1) == 84)) return NO;
    }
    if (count > MaxRows || (prefix && count != 1)) return NO;
    if (ascii) *ascii = high < 128;
    *rows = count;
    return YES;
}

// Expand one block directly into the text view's UTF-16 representation.
// Decode the shared prefix once. The body can include empty and non-ASCII lines.
static NSString *decodeBlock(sqlite3_stmt *s, int64_t *count) {
    if (sqlite3_column_type(s, 0) != SQLITE_TEXT || sqlite3_column_type(s, 1) != SQLITE_TEXT) return nil;
    const uint8_t *prefix = sqlite3_column_text(s, 0), *body = sqlite3_column_text(s, 1);
    size_t p = sqlite3_column_bytes(s, 0), n = sqlite3_column_bytes(s, 1);
    BOOL ascii;
    if (!validBody(prefix, p, YES, count, NULL) || !validBody(body, n, NO, count, &ascii) ||
        p * *count + n > MaxBytes) return nil;
    NSString *common = [[NSString alloc] initWithBytes:prefix length:p encoding:NSUTF8StringEncoding];
    if (!common) return nil;
    if (p && ascii) return R6ExpandASCII(common, body, n, *count);
    NSString *suffixes = [[NSString alloc] initWithBytes:body length:n encoding:NSUTF8StringEncoding];
    if (!p || !suffixes) return suffixes;
    NSUInteger width = common.length, length = suffixes.length;
    NSUInteger size = width * *count + length;
    unichar *buffer = malloc((size + length + 1) * sizeof(*buffer));
    if (!buffer) return nil;
    unichar *source = buffer + size;
    [common getCharacters:buffer range:NSMakeRange(0, width)];
    [suffixes getCharacters:source range:NSMakeRange(0, length)];
    NSUInteger offset = width;
    for (NSUInteger i = 0; i < length; ++i) {
        buffer[offset++] = source[i];
        if (source[i] == '\n') {
            memcpy(buffer + offset, buffer, width * sizeof(*buffer));
            offset += width;
        }
    }
    if (offset != size) { free(buffer); return nil; }
    return [[NSString alloc] initWithCharactersNoCopy:buffer length:size freeWhenDone:YES];
}

static sqlite3_stmt *reader(sqlite3 *db) {
    return R6Prepare(db, "SELECT prefix,body,(SELECT generation FROM page_info) FROM pages WHERE id=?");
}

static NSString *readPage(sqlite3_stmt *s, int64_t page, int64_t *rows, int64_t *generation) {
    if (!s) return nil;
    NSString *text = nil;
    if (sqlite3_bind_int64(s, 1, page) == SQLITE_OK && sqlite3_step(s) == SQLITE_ROW) {
        *generation = sqlite3_column_int64(s, 2);
        text = decodeBlock(s, rows);
    }
    sqlite3_reset(s);
    return text;
}

static BOOL replacePage(sqlite3 *db, R6Index index, int64_t page, int64_t oldCount,
                        NSData *data, int64_t count) {
    if (!data) return NO;
    sqlite3_stmt *s = R6Prepare(db, "UPDATE pages SET prefix=?,body=? WHERE id=?");
    if (!s) return NO;
    BOOL ok = R6WriteBlock(s, page, data.bytes, data.length) && sqlite3_changes(db) == 1;
    sqlite3_finalize(s);
    return ok && R6Adjust(db, index, page, count - oldCount);
}

BOOL R6ApplyPage(sqlite3 *target, sqlite3 *source, int64_t page, NSError **error) {
    R6Index index;
    if (!R6ReadIndex(target, &index) || page < 0 || page > (index.base - 1) / 256)
        return R6PageError(error, @"사본의 블록 번호를 확인하세요.");
    sqlite3_stmt *from = reader(source), *to = reader(target);
    int64_t generation, oldCount, count;
    NSString *text = readPage(from, page, &count, &generation);
    BOOL ok = text && readPage(to, page, &oldCount, &generation) &&
              replacePage(target, index, page, oldCount, R6PageUTF8(text), count);
    sqlite3_finalize(from);
    sqlite3_finalize(to);
    return ok || R6PageError(error, @"수정된 블록을 반영하지 못했습니다.");
}

static BOOL recordChange(sqlite3 *db, int64_t page) {
    NSString *version = NSUUID.UUID.UUIDString;
    sqlite3_stmt *s = R6Prepare(db, "INSERT INTO history(version,parent,page) VALUES(?1,"
                                   "coalesce((SELECT version FROM changes WHERE page=?2),''),?2)");
    if (!s) return NO;
    BOOL ok = sqlite3_bind_text(s, 1, version.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK &&
              sqlite3_bind_int64(s, 2, page) == SQLITE_OK && sqlite3_step(s) == SQLITE_DONE;
    sqlite3_finalize(s);
    if (!ok) return NO;
    s = R6Prepare(db, "INSERT INTO changes(page,version) VALUES(?,?) "
                      "ON CONFLICT(page) DO UPDATE SET version=excluded.version");
    if (!s) return NO;
    ok = sqlite3_bind_int64(s, 1, page) == SQLITE_OK &&
         sqlite3_bind_text(s, 2, version.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK &&
         sqlite3_step(s) == SQLITE_DONE;
    sqlite3_finalize(s);
    return ok;
}

@implementation R6Pages {
    sqlite3 *_db;
    sqlite3_stmt *_read;
    R6Index _index;
    int64_t _page;
    NSURL *_url;
    uint64_t _lastRead, _deadline;
    NSData *_weights;
    int64_t _weightsGeneration;
    BOOL _checkedWeights;
}

- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
    self = [super init];
    if (!self) return nil;
    _url = url;
    _db = R6OpenStore(url, YES, error);
    if (!_db) return nil;
    _read = reader(_db);
    if (!_read || !R6ReadIndex(_db, &_index)) {
        R6PageError(error, @"문서의 행 수를 읽을 수 없습니다.");
        return nil;
    }
    if (![self readRow:1 error:error]) return nil;
    return self;
}

// During a burst of navigation, share one read snapshot for at most 12 ms.
// A single request takes no persistent lock. Never promote a read to a write.
- (void)endRead {
    @synchronized (self) {
        if (_deadline && _db) sqlite3_exec(_db, "ROLLBACK", NULL, NULL, NULL);
        _deadline = _lastRead = 0;
    }
}

- (BOOL)loadRow:(uint64_t)row error:(NSError **)error {
    @synchronized (self) {
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (_deadline && now >= _deadline) [self endRead];
        if (_db && !_deadline && _lastRead && now - _lastRead < 12000000 &&
            sqlite3_exec(_db, "BEGIN", NULL, NULL, NULL) == SQLITE_OK) {
            uint64_t deadline = _deadline = now + 12000000;
            __weak R6Pages *owner = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_MSEC),
                           dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                R6Pages *doc = owner;
                if (doc) @synchronized (doc) {
                    if (doc->_deadline == deadline) [doc endRead];
                }
            });
        }
        _lastRead = now;
        return [self readRow:row error:error];
    }
}

- (BOOL)readRow:(uint64_t)row error:(NSError **)error {
    if (!_db || !row || row > INT64_MAX / 4) return R6PageError(error, @"행 번호를 확인하세요.");
    R6Index index = _index;
    for (int attempt = 0; attempt < 3; ++attempt) {
        int64_t page, first, n, generation;
        if (index.variable && (!_checkedWeights || _weightsGeneration != index.generation)) {
            _weights = R6SparseWeights(_db);
            _weightsGeneration = index.generation;
            _checkedWeights = YES;
        }
        if (R6Locate(_db, index, _weights, (int64_t)row, &page, &first)) {
            NSString *text = readPage(_read, page, &n, &generation);
            if (text && generation == index.generation && first + n - 1 <= index.total &&
                (int64_t)row < first + n && (index.variable || n == MIN(256, index.base - first + 1))) {
                _text = text;
                _page = page;
                _first = first;
                _total = index.total;
                _count = n;
                _index = index;
                return YES;
            }
        }
        if (!R6ReadIndex(_db, &index) || index.generation == _index.generation) break;
    }
    return R6PageError(error, @"이 행을 읽을 수 없습니다. 행 번호와 파일을 확인하세요.");
}

- (BOOL)saveText:(NSString *)text error:(NSError **)error {
    [self endRead];
    if (!_db || !text) return R6PageError(error, @"문서가 닫혔습니다.");
    if ([_text isEqualToString:text]) return YES;
    NSData *data = R6PageUTF8(text);
    int64_t n;
    if (!data || !validBody(data.length ? data.bytes : (const uint8_t *)"", data.length, NO, &n, NULL))
        return R6PageError(error, @"한 구간은 최대 4 MiB, 4,096행입니다. 제어 문자는 넣을 수 없습니다.");
    if (sqlite3_exec(_db, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK)
        return R6PageError(error, @"다른 작업이 끝난 뒤 다시 저장하세요.");
    int64_t oldCount, generation;
    NSString *old = readPage(_read, _page, &oldCount, &generation);
    if (!old || generation != _index.generation || ![old isEqualToString:_text]) {
        sqlite3_exec(_db, "ROLLBACK", NULL, NULL, NULL);
        return R6PageError(error, @"다른 곳에서 변경되었습니다. 편집 내용을 복사한 뒤 다시 여세요.");
    }
    R6Index next;
    if (!replacePage(_db, _index, _page, oldCount, data, n) || !recordChange(_db, _page) ||
        !R6ReadIndex(_db, &next) || sqlite3_exec(_db, "COMMIT", NULL, NULL, NULL) != SQLITE_OK) {
        sqlite3_exec(_db, "ROLLBACK", NULL, NULL, NULL);
        return R6PageError(error, @"저장하지 못했습니다. 파일 권한과 여유 공간을 확인하세요.");
    }
    _index = next;
    _total = next.total;
    _count = n;
    _text = [text copy];
    return YES;
}

- (BOOL)syncWithURL:(NSURL *)url error:(NSError **)error {
    [self endRead];
    struct stat a, b;
    if (!_db || !url.isFileURL || stat(_url.fileSystemRepresentation, &a) || stat(url.fileSystemRepresentation, &b) ||
        (a.st_dev == b.st_dev && a.st_ino == b.st_ino))
        return R6PageError(error, @"이 문서에서 만든 다른 동기화 사본을 선택하세요.");
    sqlite3 *peer = R6OpenStore(url, NO, error);
    if (!peer) return NO;
    BOOL ok = R6SyncPages(_db, peer, error);
    sqlite3_close(peer);
    if (!ok) return NO;
    R6Index next;
    if (!R6ReadIndex(_db, &next)) return R6PageError(error, @"동기화 후 문서를 다시 열어 주세요.");
    return [self loadRow:MIN(_first, (uint64_t)next.total) error:error];
}

- (BOOL)copyToURL:(NSURL *)url error:(NSError **)error {
    [self endRead];
    if (!_db || !url.isFileURL) return R6PageError(error, @"사본을 저장할 위치를 확인하세요.");
    return R6CopyPages(_db, url, error);
}

- (void)close {
    [self endRead];
    sqlite3_finalize(_read);
    _read = NULL;
    if (_db) sqlite3_close(_db);
    _db = NULL;
}

- (void)dealloc { [self close]; }
@end
