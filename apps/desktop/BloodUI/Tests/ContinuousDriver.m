#import <Foundation/Foundation.h>
#import "outline.h"

extern void test_picture_events(uint64_t app, uint64_t collection);

static void sendCommand(uint64_t app, uint64_t op, uint64_t arg, NSString *value) {
    NSData *bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
    assert(hg_action(app, op, arg, 0, UINT64_MAX, 0, 0, 0, bytes.bytes, bytes.length));
}

static NSString *projectedText(uint64_t app) {
    uint64_t size = hg_text(app, 0, NULL, 0);
    assert(size && size < 1024 * 1024);
    NSMutableData *bytes = [NSMutableData dataWithLength:size + 1];
    assert(hg_text(app, 0, bytes.mutableBytes, bytes.length) == size);
    return [[NSString alloc] initWithBytes:bytes.bytes length:size encoding:NSUTF8StringEncoding];
}

// Run through the same event adapter and SQLite service as the windowless
// picture test. Unique labels make a repeated or skipped row observable.
void test_document_events(uint64_t app, uint64_t collection) {
    test_picture_events(app, collection);
    sendCommand(app, 115, collection, nil);
    sendCommand(app, 3, 0, @"연속 문서");
    sendCommand(app, 8, 0, nil);
    uint64_t document = hg_query(app, 9);
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 0; i < 4100; i++) [rows addObject:[NSString stringWithFormat:@"본문 %04d", i]];
    sendCommand(app, 27, 0, [rows componentsJoinedByString:@"\n"]);
    sendCommand(app, 140, 0, nil);
    sendCommand(app, 101, hg_query(app, 23), nil);
    sendCommand(app, 100, document, nil);
    assert(hg_query(app, 87) && [projectedText(app) hasSuffix:@"본문 0063"]);
    sendCommand(app, 1, hg_query(app, 6), nil);
    sendCommand(app, 14, 1, nil);
    assert([projectedText(app) containsString:@"본문 0063\n본문 0064"]);
    sendCommand(app, 12, UINT64_MAX, nil);
    assert([projectedText(app) containsString:@"본문 0063본문 0064"]);
    sendCommand(app, 14, 3, nil);
    assert([projectedText(app) hasSuffix:@"본문 4099"]);
    sendCommand(app, 6, 0, nil);
    assert([projectedText(app) containsString:@"본문 0063\n본문 0064"]);
    sendCommand(app, 140, 0, nil);
    sendCommand(app, 14, 2, nil);
    assert([projectedText(app) hasPrefix:@"본문 0000"]);
    double box[6];
    assert(hg_rect(app, 0, 0, box, 6));
    for (int i = 0; i < 50; i++) {
        assert(hg_action(app, 19, 1, box[1] + 8, 0, 0, box[0] + 20, -200, NULL, 0));
    }
    assert(![projectedText(app) containsString:@"본문 0000"]);
    // Scrolling by itself must never move the insertion point.
    sendCommand(app, 3, 0, @"입력");
    assert([projectedText(app) hasPrefix:@"입력본문 0000"]);
    sendCommand(app, 140, 0, nil);
}
