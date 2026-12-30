#import "PageCodec.h"
#include <assert.h>

static void check(const unichar *input, NSUInteger count) {
    NSString *value = [[NSString alloc] initWithCharacters:input length:count];
    assert(value != nil);
    NSData *encoded = R6PageUTF8(value);
    NSData *expected = [value dataUsingEncoding:NSUTF8StringEncoding];
    assert(expected ? [encoded isEqualToData:expected] : encoded == nil);
}

static void checkSuffixes(void) {
    const uint8_t *empty = (const uint8_t *)"";
    assert(!R6ExpandASCII(@"p", empty, 0, 0));
    assert(!R6ExpandASCII(@"p", empty, 0, 4097));
    assert(!R6ExpandASCII(@"p", empty, SIZE_MAX, 1));
    assert(!R6ExpandASCII(@"p", empty, 4 << 20, 1));
    for (NSUInteger width = 15; width <= 33; ++width) {
        NSString *prefix = [@"가" stringByPaddingToLength:width withString:@"나" startingAtIndex:0];
        NSString *expected = [NSString stringWithFormat:@"%@a\n%@bcdefghijklmnopqrstuvwxyz", prefix, prefix];
        const char *body = "a\nbcdefghijklmnopqrstuvwxyz";
        assert([R6ExpandASCII(prefix, (const uint8_t *)body, strlen(body), 2) isEqual:expected]);
    }
    // LF at every vector position, adjacent LFs and a short tail.
    for (NSUInteger length = 0; length <= 128; ++length) {
        for (NSUInteger step = 1; step <= 32; ++step) {
            @autoreleasepool {
                uint8_t digits[128];
                NSMutableString *expected = [NSMutableString stringWithString:@"한🙂"];
                NSUInteger count = 1;
                for (NSUInteger i = 0; i < length; ++i) {
                    BOOL newline = (i + 1) % step == 0;
                    digits[i] = newline ? '\n' : 'z';
                    [expected appendString:newline ? @"\n한🙂" : @"z"];
                    if (newline) ++count;
                }
                NSString *page = R6ExpandASCII(@"한🙂", digits, length, count);
                assert([page isEqualToString:expected]);
                assert(!R6ExpandASCII(@"한🙂", digits, length, count + 1));
                assert(!R6ExpandASCII(@"한🙂", digits, length, count - 1));
            }
        }
    }
}

int main(void) {
    @autoreleasepool {
        checkSuffixes();
        unichar data[136];
        // Exercise every combination of one-, two- and three-byte lanes.
        const unichar cases[] = {0x0041, 0x07ff, 0xb098};
        for (int pattern = 0; pattern < 6561; ++pattern) {
            @autoreleasepool {
                int code = pattern;
                for (int j = 0; j < 8; ++j, code /= 3) data[j] = cases[code % 3];
                for (int j = 8; j < 136; ++j) data[j] = data[j % 8];
                check(data, 128 + pattern % 8);
            }
        }
        for (unsigned base = 0; base < 65536; base += 128) {
            for (unsigned i = 0; i < 128; i++) data[i] = base + i;
            check(data, 128);
        }
        for (int at = 0; at < 64; ++at) {
            for (int i = 0; i < 128; ++i) data[i] = 0xac00;
            data[at] = 0xd83c;
            check(data, 128);
            data[at + 1] = 0xdf37;
            check(data, 128);
        }
        for (unsigned i = 0; i < 136; ++i) {
            data[i] = (i & 1) ? 0 : 0xffff;
            check(data, i + 1);
        }
        puts("UTF-8 page encoding matched Foundation.");
    }
}
