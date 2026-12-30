#import "R6Pages.h"
#import "PageIndex.h"
#include <assert.h>

static void textFixture(NSURL *txt, NSURL *url, NSUInteger n) {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        NSString *s = i%2 ? @"한글🌷ᄀ" : @"한글🌸ㄱ";
        [rows addObject:[s stringByAppendingFormat:@"%lu", (unsigned long)i]];
    }
    NSString *source = [rows componentsJoinedByString:@"\r\n"];
    if (n % 2) source = [source stringByAppendingString:@"\r\n"];
    assert([source writeToURL:txt atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
    assert(R6ImportPages(txt, url, NULL));
    assert(!R6ImportPages(txt, url, NULL));
    R6Pages *d = [[R6Pages alloc] initWithURL:url error:NULL];
    assert(d && d.total == n);
    for (NSUInteger i = 0; i < n; i += 256) {
        assert([d loadRow:i+1 error:NULL]);
        NSString *expected = [[rows subarrayWithRange:NSMakeRange(i, MIN(n-i,256))]
                               componentsJoinedByString:@"\n"];
        assert([expected isEqual:d.text]);
    }
    assert([d saveText:@"a\n\n나\n" error:NULL]);
    assert(d.count == 4);
    assert(![d saveText:@"bad\u2028input" error:NULL]);
    assert(![d saveText:[@"" stringByPaddingToLength:4096 withString:@"\n" startingAtIndex:0] error:NULL]);
    [d close];
    d = [[R6Pages alloc] initWithURL:url error:NULL];
    assert([d loadRow:d.total error:NULL] && [d.text isEqual:@"a\n\n나\n"]);
    [d close];
    assert([[NSString stringWithContentsOfURL:txt encoding:NSUTF8StringEncoding error:NULL] isEqual:source]);
    assert([NSFileManager.defaultManager removeItemAtURL:url error:NULL]);
}

static void indexCheck(void) {
    sqlite3 *db = NULL;
    assert(sqlite3_open(":memory:", &db) == SQLITE_OK);
    assert(sqlite3_exec(db, "CREATE TABLE page_info(base,generation); INSERT INTO page_info VALUES(524289,0);"
                        "CREATE TABLE manifest(total); INSERT INTO manifest VALUES(524289);"
                        "CREATE TABLE weights(node INTEGER PRIMARY KEY,delta INTEGER)", NULL,NULL,NULL) == SQLITE_OK);
    R6Index index;
    assert(R6ReadIndex(db, &index));
    for (int64_t i = 0; i < 2048; ++i) {
        assert(R6Adjust(db,index,i,i%2 ? -3 : 7));
        assert(R6ReadIndex(db, &index));
    }
    assert(!R6SparseWeights(db));
    int64_t start = 1;
    for (int64_t i = 0; i <= 2048; ++i) {
        int64_t page, first;
        int64_t size = i==2048 ? 1 : (i%2 ? 253 : 263);
        assert(R6Locate(db,index,nil,start+size-1,&page,&first));
        assert(page == i && first == start);
        start += size;
    }
    assert(start == index.total+1);
    sqlite3_close(db);
}

int main(void) {
    @autoreleasepool {
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *files = NSFileManager.defaultManager;
        assert([files createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
        NSURL *txt = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"test.txt"]];
        NSURL *url = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"test.r6pages"]];
        for (NSNumber *n in @[@1,@2,@255,@256,@257,@511,@512,@513]) textFixture(txt,url,n.unsignedIntegerValue);
        for (NSString *s in @[@"", @"bad\u2029", @"bad\rreturn"]) {
            assert([s writeToURL:txt atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
            assert(!R6ImportPages(txt,url,NULL) && ![files fileExistsAtPath:url.path]);
        }
        const uint8_t invalid[] = {0xf0,0x9f,0x8c};
        assert([[NSData dataWithBytes:invalid length:3] writeToURL:txt atomically:YES]);
        assert(!R6ImportPages(txt,url,NULL));
        NSString *wide = [@"" stringByPaddingToLength:65535 withString:@"a" startingAtIndex:0];
        NSString *s = [wide stringByAppendingString:@"\r\n끝\n\n"];
        assert([s writeToURL:txt atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
        assert(R6ImportPages(txt,url,NULL));
        R6Pages *d = [[R6Pages alloc] initWithURL:url error:NULL];
        assert(d.total == 3 && [d.text isEqual:[wide stringByAppendingString:@"\n끝\n"]]);
        [d close];
        assert([files removeItemAtPath:dir error:NULL]);
        indexCheck();
        puts("PASS streamed import, UTF-8, size guards, reopen and disk-backed row lookup");
    }
}
