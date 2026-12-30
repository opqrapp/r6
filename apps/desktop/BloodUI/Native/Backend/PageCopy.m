#import "PageSync.h"
#import "PageIndex.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/clonefile.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static BOOL backupDatabase(sqlite3 *source, NSURL *stage) {
    // A rollback-journal database is self-contained under a reserved lock.
    // WAL snapshots or files on other volumes require SQLite's online backup.
    if (sqlite3_exec(source, "BEGIN IMMEDIATE", NULL, NULL, NULL) != SQLITE_OK) return NO;
    sqlite3_stmt *mode = R6Prepare(source, "PRAGMA main.journal_mode");
    int moved = 1;
    const char *path = sqlite3_db_filename(source, "main");
    BOOL cloned = mode && path && sqlite3_step(mode) == SQLITE_ROW &&
        sqlite3_column_text(mode, 0) && !strcmp((const char *)sqlite3_column_text(mode, 0), "delete") &&
        sqlite3_file_control(source, "main", SQLITE_FCNTL_HAS_MOVED, &moved) == SQLITE_OK && !moved &&
        clonefile(path, stage.fileSystemRepresentation, CLONE_NOFOLLOW) == 0;
    sqlite3_finalize(mode);
    if (sqlite3_exec(source, "ROLLBACK", NULL, NULL, NULL) != SQLITE_OK) return NO;
    if (cloned) return chmod(stage.fileSystemRepresentation, 0600) == 0;

    int fd = open(stage.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0 || close(fd) != 0) return NO;
    sqlite3 *copy = NULL;
    BOOL ok = sqlite3_open_v2(stage.fileSystemRepresentation, &copy,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, NULL) == SQLITE_OK;
    // Hold one read snapshot to prevent another writer repeatedly restarting the backup.
    if (ok && sqlite3_exec(source, "BEGIN", NULL, NULL, NULL) == SQLITE_OK) {
        sqlite3_backup *backup = sqlite3_backup_init(copy, "main", source, "main");
        int code = SQLITE_ERROR;
        if (backup) {
            do {
                code = sqlite3_backup_step(backup, 256);
            } while (code == SQLITE_OK);
        }
        ok = sqlite3_backup_finish(backup) == SQLITE_OK && code == SQLITE_DONE;
        if (sqlite3_exec(source, "ROLLBACK", NULL, NULL, NULL) != SQLITE_OK) ok = NO;
    } else {
        ok = NO;
    }
    // Publish a single self-contained database, even if the source uses WAL.
    if (ok) ok = sqlite3_exec(copy, "PRAGMA journal_mode=DELETE", NULL, NULL, NULL) == SQLITE_OK;
    return sqlite3_close(copy) == SQLITE_OK && ok;
}

static BOOL destinationAvailable(NSURL *url) {
    for (NSString *suffix in @[@"", @"-wal", @"-shm", @"-journal"]) {
        NSString *path = [url.path stringByAppendingString:suffix];
        struct stat info;
        if (lstat(path.fileSystemRepresentation, &info) == 0 || errno != ENOENT) return NO;
    }
    return YES;
}

BOOL R6PublishPages(NSURL *url, BOOL (^write)(NSURL *stage)) {
    BOOL ok = NO;
    char parent[PATH_MAX];
    if (url.isFileURL &&
        realpath(url.URLByDeletingLastPathComponent.fileSystemRepresentation, parent)) {
        NSURL *directory = [NSURL fileURLWithFileSystemRepresentation:parent isDirectory:YES relativeToURL:nil];
        NSURL *destination = [directory URLByAppendingPathComponent:url.lastPathComponent];
        NSString *name = [@".r6-copy-" stringByAppendingString:NSUUID.UUID.UUIDString];
        NSURL *folder = [directory URLByAppendingPathComponent:name isDirectory:YES];
        if (destinationAvailable(destination) && mkdir(folder.fileSystemRepresentation, 0700) == 0) {
            NSURL *stage = [folder URLByAppendingPathComponent:@"replica.sqlite"];
            ok = write(stage) && destinationAvailable(destination)
                 && renamex_np(stage.fileSystemRepresentation, destination.fileSystemRepresentation, RENAME_EXCL) == 0;
            [NSFileManager.defaultManager removeItemAtURL:folder error:NULL];
        }
    }
    return ok;
}

BOOL R6CopyPages(sqlite3 *db, NSURL *url, NSError **error) {
    BOOL ok = db && sqlite3_get_autocommit(db) &&
              R6PublishPages(url, ^BOOL(NSURL *stage) { return backupDatabase(db, stage); });
    if (!ok && error) {
        *error = [NSError errorWithDomain:@"dotbeam.pagesync" code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"동기화 사본을 만들지 못했습니다. 새 파일 이름과 저장 공간을 확인하세요."
        }];
    }
    return ok;
}
