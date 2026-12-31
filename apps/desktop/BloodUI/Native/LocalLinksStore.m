#import "LocalLinksStore.h"
#import <sqlite3.h>
#import <sys/stat.h>

#ifdef R6_BLOOD_TESTS
static NSURL *testDirectory;

void HGSetTestLocalLinkDirectory(NSURL *directory) {
    testDirectory = directory;
}
#endif

static NSURL *linkDirectory(void) {
#ifdef R6_BLOOD_TESTS
    return testDirectory;
#elif defined(R6_NATIVE_CHECKS)
    static NSURL *directory;
    if (!directory) {
        directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    }
    return directory;
#else
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if (!bundle.length) return nil;
    NSURL *support = [NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory
        inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
    return [support.URLByResolvingSymlinksInPath URLByAppendingPathComponent:bundle isDirectory:YES];
#endif
}

static sqlite3 *openStore(void) {
    NSURL *root = linkDirectory();
    if (!root.isFileURL) return NULL;
    const char *path = root.fileSystemRepresentation;
    struct stat info;
    if ((mkdir(path, 0700) && errno != EEXIST) || lstat(path, &info) || !S_ISDIR(info.st_mode)) return NULL;
    // /var is a symlink on macOS. Resolve the trusted parent before NOFOLLOW.
    char resolved[PATH_MAX];
    if (!realpath(path, resolved)) return NULL;
    NSURL *parent = [NSURL fileURLWithFileSystemRepresentation:resolved isDirectory:YES relativeToURL:nil];
    NSURL *file = [parent URLByAppendingPathComponent:@"LocalLinks.sqlite" isDirectory:NO];
    sqlite3 *db = NULL;
    int mode = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW;
    const char *schema = "CREATE TABLE IF NOT EXISTS links (href TEXT PRIMARY KEY, path TEXT NOT NULL)";
    if (sqlite3_open_v2(file.fileSystemRepresentation, &db, mode, NULL) != SQLITE_OK ||
        sqlite3_exec(db, schema, NULL, NULL, NULL) != SQLITE_OK) {
        sqlite3_close(db);
        return NULL;
    }
    return db;
}

static BOOL validReference(NSString *href) {
    NSString *prefix = @"dotbeam-local:";
    if (![href isKindOfClass:NSString.class] || href.length != prefix.length + 36 || ![href hasPrefix:prefix]) return NO;
    NSString *suffix = [href substringFromIndex:prefix.length];
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:suffix];
    return [uuid.UUIDString.lowercaseString isEqual:suffix];
}

static BOOL validTarget(NSURL *target) {
    if (![target isKindOfClass:NSURL.class] || !target.isFileURL || target.baseURL || target.isFileReferenceURL ||
        target.host.length || target.user || target.password || target.port || target.query || target.fragment) return NO;
    NSString *path = target.path;
    if (![path hasPrefix:@"/"] || [path hasPrefix:@"//"] || [path lengthOfBytesUsingEncoding:NSUTF8StringEncoding] >= PATH_MAX ||
        [path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound ||
        [path rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return NO;
    return ![path.pathComponents containsObject:@".."] && ![path.pathComponents containsObject:@"."];
}

BOOL HGReadLocalLink(NSString *href, NSURL **target) {
    *target = nil;
    if (!validReference(href)) return NO;
    sqlite3 *db = openStore();
    if (!db) return NO;
    sqlite3_stmt *query = NULL;
    BOOL ok = sqlite3_prepare_v2(db, "SELECT path FROM links WHERE href=?", -1, &query, NULL) == SQLITE_OK &&
              sqlite3_bind_text(query, 1, href.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK;
    if (ok) {
        int result = sqlite3_step(query);
        ok = result == SQLITE_DONE;
        if (result == SQLITE_ROW && sqlite3_column_type(query, 0) == SQLITE_TEXT) {
            int size = sqlite3_column_bytes(query, 0);
            if (size > 0 && size < PATH_MAX) {
                NSString *path = [[NSString alloc] initWithBytes:sqlite3_column_text(query, 0)
                    length:size encoding:NSUTF8StringEncoding];
                NSURL *url = [path hasPrefix:@"/"] ? [NSURL fileURLWithPath:path isDirectory:NO] : nil;
                ok = validTarget(url) && [url.path isEqual:path];
                if (ok) *target = url;
            }
        }
    }
    sqlite3_finalize(query);
    sqlite3_close(db);
    return ok;
}

// New references never replace an existing mapping. Reconnection compares
// the value displayed before the file picker opened, including a missing row.
static BOOL storeLinks(NSDictionary<NSString *, NSURL *> *links, NSURL *previous) {
    if (!links.count || links.count > 16384) return NO;
    sqlite3 *db = openStore();
    if (!db) return NO;
    sqlite3_stmt *write = NULL;
    const char *sql = previous ? "UPDATE links SET path=? WHERE href=? AND path=?" :
                                 "INSERT INTO links(path, href) VALUES (?, ?)";
    BOOL ok = sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL) == SQLITE_OK &&
              sqlite3_prepare_v2(db, sql, -1, &write, NULL) == SQLITE_OK;
    for (NSString *href in links) {
        NSURL *url = links[href];
        if (!ok || !validReference(href) || !validTarget(url)) { ok = NO; break; }
        ok = sqlite3_reset(write) == SQLITE_OK &&
             sqlite3_bind_text(write, 1, url.path.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK &&
             sqlite3_bind_text(write, 2, href.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK &&
             (!previous || sqlite3_bind_text(write, 3, previous.path.UTF8String, -1, SQLITE_TRANSIENT) == SQLITE_OK) &&
             sqlite3_step(write) == SQLITE_DONE && sqlite3_changes(db) == 1;
    }
    sqlite3_finalize(write);
    if (ok) ok = sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) == SQLITE_OK;
    if (!ok) sqlite3_exec(db, "ROLLBACK", NULL, NULL, NULL);
    sqlite3_close(db);
    return ok;
}

BOOL HGSaveLocalLinks(NSDictionary<NSString *, NSURL *> *links) {
    return !links.count || storeLinks(links, nil);
}

BOOL HGReconnectLocalLink(NSString *href, NSURL *previous, NSURL *replacement) {
    if (!validReference(href) || !validTarget(replacement) || (previous && !validTarget(previous))) return NO;
    return storeLinks(@{href:replacement}, previous);
}
