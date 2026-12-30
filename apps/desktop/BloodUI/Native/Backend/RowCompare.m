#include <sqlite3.h>
#include <stdint.h>
#include <string.h>

static int equalColumn(sqlite3_stmt *stmt, int col, const uint8_t *bytes, size_t size) {
    if (sqlite3_column_type(stmt, col) != SQLITE_TEXT || !size) return 0;
    const uint8_t *text = sqlite3_column_text(stmt, col);
    return text && (size_t)sqlite3_column_bytes(stmt, col) == size && !memcmp(text, bytes, size);
}

// Compare without allocating strings for unchanged roots. A mismatch or
// malformed column leaves the previous rank untouched for the checked reader.
uint64_t r6_compare_root(sqlite3_stmt *stmt, const uint8_t *id, size_t idSize,
                         const uint8_t *json, size_t jsonSize,
                         uint8_t *last, size_t capacity, size_t previous) {
    if (previous > capacity || sqlite3_column_type(stmt, 1) != SQLITE_NULL ||
        sqlite3_column_type(stmt, 2) != SQLITE_TEXT ||
        !equalColumn(stmt, 0, id, idSize) || !equalColumn(stmt, 3, json, jsonSize)) return 0;
    const uint8_t *rank = sqlite3_column_text(stmt, 2);
    size_t n = (size_t)sqlite3_column_bytes(stmt, 2);
    if (!rank || !n || n > capacity || rank[n-1] == '0') return 0;
    int cmp = memcmp(last, rank, previous < n ? previous : n);
    if (cmp > 0 || (cmp == 0 && previous >= n)) return 0;
    for (size_t i = 0; i < n; i++) {
        uint8_t c = rank[i];
        if ((c < '0' || c > '9') && (c < 'a' || c > 'f')) return 0;
    }
    memcpy(last, rank, n);
    return n;
}

#include <time.h>
#include <stdlib.h>

// Adjacent edits share SQLite index pages. The 74 random bits keep
// concurrent writers independent even with skewed or repeated clocks.
void r6_row_uuid(uint8_t *bytes, size_t count) {
    if (count != 16) abort();
    uint64_t millis = clock_gettime_nsec_np(CLOCK_REALTIME) / 1000000;
    for (int i = 5; i >= 0; --i, millis >>= 8) bytes[i] = (uint8_t)millis;
    arc4random_buf(bytes + 6, 10);
    bytes[6] = (bytes[6] & 0x0f) | 0x70;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
}
