#pragma once

#import <Foundation/Foundation.h>
#include <sqlite3.h>

// Caller opens validated stores and serializes access to both connections.
// A copy retains the original document identity. The destination must not exist.
BOOL R6CopyPages(sqlite3 *db, NSURL *url, NSError **error);
BOOL R6SyncPages(sqlite3 *local, sqlite3 *peer, NSError **error);

// Called inside both transactions. Replace only the block and index.
// R6SyncPages transfers missing history and advances changes.version.
BOOL R6ApplyPage(sqlite3 *target, sqlite3 *source, int64_t page, NSError **error);
