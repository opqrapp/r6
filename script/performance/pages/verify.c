// Verify the physical rows in the fixture, independently of the page benchmarks.
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void require(int ok, const char *field, int64_t row) {
    if (ok) return;
    fprintf(stderr, "Invalid %s near zero-based row %lld\n", field, (long long)row);
    exit(EXIT_FAILURE);
}

static sqlite3_stmt *prepare(sqlite3 *db, const char *sql) {
    sqlite3_stmt *stmt = NULL;
    require(sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK, "query", 0);
    return stmt;
}

static void verify_page(sqlite3_stmt *stmt, int64_t first) {
    const char prefix[] = "다음 회의 준비다음 회의 준비다음 회의 준비기록 번호 ";
    require(sqlite3_column_int64(stmt, 0) == first / 256, "page id", first);
    const unsigned char *name = sqlite3_column_text(stmt, 1);
    require(name && sqlite3_column_bytes(stmt, 1) == sizeof(prefix)-1 &&
            !memcmp(name, prefix, sizeof(prefix)-1), "prefix", first);
    const unsigned char *body = sqlite3_column_text(stmt, 2);
    require(body && sqlite3_column_bytes(stmt, 2) == 256*11-1, "body size", first);
    for (int i = 0; i < 256; ++i) {
        if (i) require(*body++ == '\n', "separator", first + i);
        int64_t number = 0;
        for (int j = 0; j < 10; ++j) {
            unsigned digit = *body++ - '0';
            require(digit < 10, "digit", first + i);
            number = number * 10 + digit;
        }
        require(number == first + i, "row number", first + i);
    }
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    sqlite3 *db = NULL;
    require(sqlite3_open_v2(argv[1], &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK, "file", 0);
    require(sqlite3_exec(db, "BEGIN", NULL, NULL, NULL) == SQLITE_OK, "snapshot", 0);
    sqlite3_stmt *manifest = prepare(db, "SELECT total FROM manifest");
    require(sqlite3_step(manifest) == SQLITE_ROW, "manifest", 0);
    int64_t total = sqlite3_column_int64(manifest, 0);
    require(total >= 256 && total <= 1000000000 && total % 256 == 0 &&
            sqlite3_step(manifest) == SQLITE_DONE, "manifest count", 0);
    require(sqlite3_finalize(manifest) == SQLITE_OK, "manifest query", 0);
    sqlite3_stmt *pages = prepare(db, "SELECT id,prefix,body FROM pages ORDER BY id");
    for (int64_t row = 0; row < total; row += 256) {
        require(sqlite3_step(pages) == SQLITE_ROW, "missing page", row);
        verify_page(pages, row);
    }
    require(sqlite3_step(pages) == SQLITE_DONE, "extra page", total);
    require(sqlite3_finalize(pages) == SQLITE_OK, "page query", total);
    require(sqlite3_close(db) == SQLITE_OK, "close", total);
    printf("verified pages=%lld rows=%lld first=0 last=%lld\n",
           (long long)(total/256), (long long)total, (long long)(total-1));
}
