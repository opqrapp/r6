// Link the actual desktop store without opening a window.
#import "PageIndex.h"
#import "PageSync.h"
#import "R6Pages.h"
#include <assert.h>
#include <unistd.h>

static void run(sqlite3 *db, const char *sql) {
    assert(sqlite3_exec(db, sql, NULL, NULL, NULL) == SQLITE_OK);
}

static int64_t total(sqlite3 *db) {
    R6Index index;
    assert(R6ReadIndex(db, &index));
    return index.total;
}

static int stopCommit(void *argument) {
    (void)argument;
    return 1;
}

static void retryInterruptedCommit(NSURL *source, NSURL *peer) {
    NSError *error = nil;
    sqlite3 *a = R6OpenStore(source, NO, &error);
    sqlite3 *b = R6OpenStore(peer, NO, &error);
    assert(a && b && total(a) == 259 && total(b) == 259);
    sqlite3_commit_hook(b, stopCommit, NULL);
    assert(!R6SyncPages(a, b, &error) && error.code == 4);
    assert(total(a) == 5 && total(b) == 259);
    assert(sqlite3_get_autocommit(a) && sqlite3_get_autocommit(b));
    sqlite3_commit_hook(b, NULL, NULL);
    assert(R6SyncPages(a, b, &error) && total(a) == 5 && total(b) == 5);
    assert(R6SyncPages(a, b, &error) && total(a) == 5 && total(b) == 5);
    run(b, "INSERT INTO history VALUES('01234567-0123-4567-89AB-0123456789AB',"
           "'01234567-0123-4567-89AB-0123456789AB',2);"
           "INSERT INTO changes VALUES(2,'01234567-0123-4567-89AB-0123456789AB');");
    assert(!R6SyncPages(a, b, &error) && error.code == 5);
    run(a, "UPDATE page_info SET identity='FE543210-1234-5678-1234-789012345678'");
    assert(!R6SyncPages(a, b, &error) && error.code == 3);
    assert(sqlite3_close(a) == SQLITE_OK && sqlite3_close(b) == SQLITE_OK);
}

static void divergentHistories(NSURL *source, NSURL *peer) {
    NSError *error = nil;
    R6Pages *a = [[R6Pages alloc] initWithURL:source error:&error];
    assert([a.text isEqualToString:@"왼쪽\n두 번째"]);
    assert([a loadRow:3 error:&error] && [a.text isEqualToString:@"오른쪽\n네 번째"]);
    R6Pages *b = [[R6Pages alloc] initWithURL:peer error:&error];
    assert(b && [b loadRow:3 error:&error] && [a.text isEqualToString:b.text]);
    assert([a saveText:@"새 버전" error:&error]);
    assert([a saveText:@"왼쪽 변경" error:&error]);
    assert([b saveText:@"오른쪽 변경" error:&error]);
    assert([b loadRow:1 error:&error] && [b saveText:@"다른 구간" error:&error]);
    assert(![a syncWithURL:peer error:&error] && error.code == 409);
    assert([a.text isEqualToString:@"왼쪽 변경"]);
    assert([a loadRow:1 error:&error] && [a.text isEqualToString:@"왼쪽\n두 번째"]);
    assert([b loadRow:2 error:&error] && [b.text isEqualToString:@"오른쪽 변경"]);
    [a close];
    [b close];
}

static void fixture(NSURL *source) {
    sqlite3 *db = NULL;
    assert(sqlite3_open(source.fileSystemRepresentation, &db) == SQLITE_OK);
    run(db, "PRAGMA journal_mode=WAL;"
            "CREATE TABLE pages(id INTEGER PRIMARY KEY,prefix TEXT NOT NULL,body TEXT NOT NULL);"
            "CREATE TABLE manifest(total INTEGER NOT NULL); INSERT INTO manifest VALUES(513);"
            "INSERT INTO pages VALUES(0,'',replace(hex(zeroblob(255)),'00',char(10))),"
            "(1,'',replace(hex(zeroblob(255)),'00',char(10))),(2,'','끝');");
    assert(sqlite3_close(db) == SQLITE_OK);
}

int main(void) {
    @autoreleasepool {
        char path[PATH_MAX];
        assert(realpath(NSTemporaryDirectory().fileSystemRepresentation, path));
        NSURL *folder = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
        NSString *name = NSUUID.UUID.UUIDString;
        NSURL *source = [folder URLByAppendingPathComponent:[name stringByAppendingString:@".r6pages"]];
        NSURL *peer = [folder URLByAppendingPathComponent:[name stringByAppendingString:@"-copy.r6pages"]];
        fixture(source);
        NSError *error = nil;
        R6Pages *a = [[R6Pages alloc] initWithURL:source error:&error];
        assert(a && [a copyToURL:peer error:&error]);
        assert(![a copyToURL:peer error:&error]);
        assert(![a syncWithURL:source error:&error]);
        R6Pages *b = [[R6Pages alloc] initWithURL:peer error:&error];
        assert(b && [b loadRow:257 error:&error]);
        assert([a saveText:@"왼쪽" error:&error] && [a saveText:@"왼쪽\n두 번째" error:&error]);
        assert([b saveText:@"오른쪽" error:&error] && [b saveText:@"오른쪽\n네 번째" error:&error]);
        [a close];
        [b close];
        retryInterruptedCommit(source, peer);
        assert(!unlink(peer.fileSystemRepresentation));
        a = [[R6Pages alloc] initWithURL:source error:&error];
        assert(a && [a copyToURL:peer error:&error]);
        [a close];
        divergentHistories(source, peer);
        assert(!unlink(source.fileSystemRepresentation) && !unlink(peer.fileSystemRepresentation));
        puts("PASS paged store copy, multi-generation sync, retry, idempotence, identity and conflicts");
    }
}
