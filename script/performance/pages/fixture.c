// Build a real SQLite file. Every suffix is stored, including leading zeros.
#include <assert.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <fcntl.h>

static void check(sqlite3 *db, int rc) {
    if (rc != SQLITE_OK) {
        fprintf(stderr, "SQLite %d: %s\n", rc, sqlite3_errmsg(db));
        exit(1);
    }
}
static void exec(sqlite3 *db, const char *sql) {
    check(db, sqlite3_exec(db, sql, NULL, NULL, NULL));
}
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    long pages = strtol(argv[2], NULL, 10);
    if (pages < 1 || pages > 3906250) return 2;
    int fd = open(argv[1], O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (fd < 0) { perror(argv[1]); return 1; }
    close(fd);
    sqlite3 *db = NULL;
    check(db, sqlite3_open_v2(argv[1], &db, SQLITE_OPEN_READWRITE, NULL));
    exec(db, "CREATE TABLE pages(id INTEGER PRIMARY KEY,prefix TEXT NOT NULL,body TEXT NOT NULL);"
             "CREATE TABLE manifest(total INTEGER NOT NULL);BEGIN");
    sqlite3_stmt *s = NULL;
    check(db, sqlite3_prepare_v2(db, "INSERT INTO pages VALUES(?,?,?)", -1, &s, NULL));
    const char *prefix = "다음 회의 준비다음 회의 준비다음 회의 준비기록 번호 ";
    check(db, sqlite3_bind_text(s, 2, prefix, -1, SQLITE_STATIC));
    char body[256 * 11];
    for (long page = 0; page < pages; ++page) {
        for (int row = 0; row < 256; ++row) {
            uint32_t value = page * 256 + row;
            for (int i = 9; i >= 0; --i) {
                body[row * 11 + i] = '0' + value % 10;
                value /= 10;
            }
            body[row * 11 + 10] = '\n';
        }
        check(db, sqlite3_bind_int64(s, 1, page));
        check(db, sqlite3_bind_text(s, 3, body, sizeof(body)-1, SQLITE_TRANSIENT));
        if (sqlite3_step(s) != SQLITE_DONE) check(db, sqlite3_errcode(db));
        check(db, sqlite3_reset(s));
        if ((page+1) % 16384 == 0) exec(db, "COMMIT;BEGIN");
        if ((page+1) % 262144 == 0) fprintf(stderr, "%ld rows\n", (page+1)*256);
    }
    check(db, sqlite3_finalize(s));
    exec(db, "INSERT INTO manifest SELECT (max(id)+1)*256 FROM pages;COMMIT");
    check(db, sqlite3_close(db));
}
