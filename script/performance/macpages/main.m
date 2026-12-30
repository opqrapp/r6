// Headless R6Pages load, plain text mutation, UTF-8 output. No AppKit or I/O on save.
#import "R6Pages.h"
#import "PageCodec.h"
#include "measure.h"

static void probe(R6Pages *doc, uint64_t total, uint64_t page, BOOL isolated) {
    NSError *error = nil;
    uint64_t first = page * 256 + 1;
    uint64_t start = tick();
    if (![doc loadRow:first error:&error]) {
        fprintf(stderr, "load failed: %s\n", error.localizedDescription.UTF8String);
        abort();
    }
    NSString *text = doc.text;
    if (isolated) [doc endRead];
    uint64_t loaded = tick();
    NSMutableString *edited = [text mutableCopy];
    NSRange endOfLine = [edited rangeOfString:@"\n"];
    [edited insertString:@"\n" atIndex:endOfLine.location];
    uint64_t split = tick();
    NSData *encoded = R6PageUTF8(edited);
    uint64_t end = tick();
    assert(doc.first == first && doc.count == 256 && doc.total == total);
    assert(endOfLine.location == 40 && text.length == 256 * 41 - 1);
    report_page("mac", total, page, loaded - start, split - loaded, end - split, encoded.bytes, encoded.length);
}

int main(int argc, char **argv) {
    if (argc != 2 && (argc != 3 || strcmp(argv[2], "--isolated"))) return 2;
    BOOL isolated = argc == 3;
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSError *error = nil;
        R6Pages *doc = [[R6Pages alloc] initWithURL:url error:&error];
        if (!doc) {
            fprintf(stderr, "open failed: %s\n", error.localizedDescription.UTF8String);
            return 1;
        }
        uint64_t total = doc.total;
        [doc endRead];
        start_csv();
        for (uint64_t i = 0; i < 1003; ++i) {
            @autoreleasepool {
                probe(doc, total, seek_page(total, i), isolated);
            }
        }
        [doc close];
    }
}
