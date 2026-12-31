#import <Foundation/Foundation.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import "PasteboardText.h"

extern void test_picture_events(uint64_t app, uint64_t collection);

static void sendCommand(uint64_t app, HGAction op, uint64_t arg, NSString *value) {
    NSData *bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
    assert(hg_action(app, op, arg, 0, UINT64_MAX, 0, 0, 0, bytes.bytes, bytes.length));
}

static NSString *projectedText(uint64_t app) {
    uint64_t size = hg_text(app, HGTextBody, NULL, 0);
    assert(size && size < 1024 * 1024);
    NSMutableData *bytes = [NSMutableData dataWithLength:size + 1];
    assert(hg_text(app, HGTextBody, bytes.mutableBytes, bytes.length) == size);
    return [[NSString alloc] initWithBytes:bytes.bytes length:size encoding:NSUTF8StringEncoding];
}

static void scrollPastSelection(uint64_t app) {
    double box[6];
    assert(hg_rect(app, 0, 0, box, 6));
    for (int i = 0; i < 50; i++) {
        assert(hg_action(app, HGScroll, 1, box[1] + 8, 0, 0, box[0] + 20, -200, NULL, 0));
    }
    assert(![projectedText(app) containsString:@"본문 0000"]);
    assert(!hg_text(app, HGTextPasteTarget, NULL, 0));
}

static NSString *pasteTarget(uint64_t app) {
    uint8_t bytes[1024];
    uint64_t length = hg_text(app, HGTextPasteTarget, bytes, sizeof(bytes));
    assert(length && length <= sizeof(bytes));
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

static void testParkedPaste(uint64_t app) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    assert([item setString:@"[자료](file:///tmp/private.html)" forType:NSPasteboardTypeString]);
    HGExternalPaste *paste = HGReadExternalPaste(item);
    assert(paste.clip.length && paste.localLinks.count == 1);
    for (NSNumber *prepare in @[@NO, @YES]) {
        for (NSNumber *save in @[@NO, @YES]) {
            NSString *target = pasteTarget(app);
            scrollPastSelection(app);
            // The temporary section starts in code, while the actual selection
            // is in prose. A code bypass here would insert the literal path.
            assert(hg_query(app, HGCodeSelection));
            if (prepare.boolValue) {
                sendCommand(app, HGCopy, HGNoArgument, nil);
                assert(!hg_query(app, HGCodeSelection) && [pasteTarget(app) isEqual:target]);
                assert([projectedText(app) hasPrefix:@"본문 0000"]);
            }
            sendCommand(app, HGPasteRich, HGNoArgument, paste.clip);
            assert([projectedText(app) hasPrefix:@"자료본문 0000"]);
            if (save.boolValue) sendCommand(app, HGSave, HGNoArgument, nil);
            sendCommand(app, HGUndo, HGNoArgument, nil);
            assert([projectedText(app) hasPrefix:@"본문 0000"] && !hg_query(app, HGSelectionStart));
            sendCommand(app, HGSave, HGNoArgument, nil);
        }
    }
}

// Run through the same event adapter and SQLite service as the windowless
// picture test. Unique labels make a repeated or skipped row observable.
void test_document_events(uint64_t app, uint64_t collection) {
    test_picture_events(app, collection);
    sendCommand(app, HGNewDocument, collection, nil);
    sendCommand(app, HGInsert, HGNoArgument, @"연속 문서");
    sendCommand(app, HGNewline, HGNoArgument, nil);
    uint64_t document = hg_query(app, HGDocument);
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 0; i < 4100; i++) [rows addObject:[NSString stringWithFormat:@"본문 %04d", i]];
    sendCommand(app, HGPaste, HGNoArgument, [rows componentsJoinedByString:@"\n"]);
    sendCommand(app, HGSelect, 256 * [@"본문 0000\n" length], nil);
    sendCommand(app, HGSetStyle, HGStyleCodeBlock, nil);
    sendCommand(app, HGMove, HGMoveDocumentStart, nil);
    sendCommand(app, HGSave, HGNoArgument, nil);
    sendCommand(app, HGCloseTab, hg_query(app, HGCurrentTab), nil);
    sendCommand(app, HGOpenDocument, document, nil);
    assert(hg_query(app, HGSectionDocument) && [projectedText(app) hasSuffix:@"본문 0063"]);
    sendCommand(app, HGSelect, hg_query(app, HGLength), nil);
    sendCommand(app, HGMove, HGMoveForward, nil);
    assert([projectedText(app) containsString:@"본문 0063\n본문 0064"]);
    sendCommand(app, HGDeleteBackward, UINT64_MAX, nil);
    assert([projectedText(app) containsString:@"본문 0063본문 0064"]);
    sendCommand(app, HGMove, HGMoveDocumentEnd, nil);
    assert([projectedText(app) hasSuffix:@"본문 4099"]);
    sendCommand(app, HGUndo, HGNoArgument, nil);
    assert([projectedText(app) containsString:@"본문 0063\n본문 0064"]);
    sendCommand(app, HGSave, HGNoArgument, nil);
    sendCommand(app, HGMove, HGMoveDocumentStart, nil);
    assert([projectedText(app) hasPrefix:@"본문 0000"]);
    testParkedPaste(app);
    scrollPastSelection(app);
    // Scrolling by itself must never move the insertion point.
    sendCommand(app, HGInsert, HGNoArgument, @"입력");
    assert([projectedText(app) hasPrefix:@"입력본문 0000"]);
    sendCommand(app, HGSave, HGNoArgument, nil);
}
