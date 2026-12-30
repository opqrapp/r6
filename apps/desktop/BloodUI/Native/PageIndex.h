#pragma once
#import <Foundation/Foundation.h>
#include <sqlite3.h>

// Immutable physical block IDs, one-based logical rows. Only changed
// row counts allocate nodes in the Fenwick tree.
typedef struct {
    int64_t base;
    int64_t total;
    int64_t generation;
    BOOL variable;
} R6Index;
BOOL R6ReadIndex(sqlite3 *db, R6Index *index);
NSData *R6SparseWeights(sqlite3 *db);
BOOL R6Locate(sqlite3 *db, R6Index index, NSData *cache, int64_t row, int64_t *page, int64_t *first);
BOOL R6Adjust(sqlite3 *db, R6Index index, int64_t page, int64_t delta);
BOOL R6PageError(NSError **error, NSString *reason);
sqlite3_stmt *R6Prepare(sqlite3 *db, const char *sql);
sqlite3 *R6OpenStore(NSURL *url, BOOL initialize, NSError **error);
BOOL R6PublishPages(NSURL *url, BOOL (^write)(NSURL *stage));
BOOL R6WriteBlock(sqlite3_stmt *stmt, int64_t page, const uint8_t *data, size_t n);
