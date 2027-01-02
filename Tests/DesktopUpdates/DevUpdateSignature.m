#import "DevUpdateSignature.h"
#import "outline.h"
#include <assert.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 3 && blood_thread_enter() == 0);
        // Keep a complete signed preview.xml. Its footer authenticates the exact bytes before it.
        NSData *xml = [NSData dataWithContentsOfFile:@(argv[1])];
        assert(HGVerifyPreviewFeed(xml));
        NSMutableData *changed = [xml mutableCopy];
        ((uint8_t *)changed.mutableBytes)[32] ^= 1;
        assert(!HGVerifyPreviewFeed(changed));
        changed = [xml mutableCopy];
        [changed appendData:xml];
        assert(!HGVerifyPreviewFeed(changed));
        assert(!HGVerifyPreviewFeed([xml subdataWithRange:NSMakeRange(0, 2361)]));
        changed = [xml mutableCopy];
        NSRange size = [changed rangeOfData:[@"2361" dataUsingEncoding:NSASCIIStringEncoding]
                                   options:NSDataSearchBackwards range:NSMakeRange(0, changed.length)];
        assert(size.location != NSNotFound);
        [changed replaceBytesInRange:size withBytes:"2360"];
        assert(!HGVerifyPreviewFeed(changed));
        blood_thread_leave();

        // Reuse the signed payload to exercise file verification without a network or a real ZIP.
        NSURL *file = [NSURL fileURLWithPath:@(argv[2])];
        NSString *signature = @"ZmhKgEWX5Jzvw7qB6jNxgZh2YLdxczjGMW+x8sZCrkBmpLIp8zVjEzmTMUrziE1rqlrq4fUOlHOW/yS+Es5dCA==";
        assert(!HGVerifyPreviewArchive(file, signature));
        assert([[xml subdataWithRange:NSMakeRange(0, 2361)] writeToURL:file atomically:YES]);
        assert(HGVerifyPreviewArchive(file, signature));
        assert(!HGVerifyPreviewArchive(file, @"invalid"));
        assert([xml writeToURL:file atomically:YES]);
        assert(!HGVerifyPreviewArchive(file, signature));
    }
    return 0;
}
