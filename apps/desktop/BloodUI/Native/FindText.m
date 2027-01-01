#import <Foundation/Foundation.h>
#import <time.h>

extern bool dp_find_task_cancelled(void);
uint64_t dp_find_clock(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC); }

static NSString *string(const uint8_t *bytes, size_t count) {
    return [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
}

static NSString *folded(NSString *text, bool lower) {
    NSString *normal = text.precomposedStringWithCanonicalMapping;
    return lower ? normal.lowercaseString : normal;
}

uint64_t dp_find_fold(const uint8_t *bytes, size_t count, bool lower, uint8_t *out, size_t capacity) {
    @autoreleasepool {
        NSString *key = folded(string(bytes, count), lower);
        NSUInteger n = [key lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (n && capacity >= n) [key getBytes:out maxLength:n usedLength:NULL encoding:NSUTF8StringEncoding
                                      options:0 range:NSMakeRange(0, key.length) remainingRange:NULL];
        return n;
    }
}

// A decomposed grapheme can contract under NFC, or grow when lowercased.
// Map each folded UTF-16 unit to the original composed character's [start,end).
bool dp_find_map(const uint8_t *bytes, size_t count, bool lower, uint64_t *out, size_t length) {
    @autoreleasepool {
        NSString *source = string(bytes, count);
        __block size_t i = 0;
        bool direct = source.length == length / 2 && [source isEqualToString:source.precomposedStringWithCanonicalMapping];
        NSStringEnumerationOptions flags = NSStringEnumerationByComposedCharacterSequences;
        if (direct) flags |= NSStringEnumerationSubstringNotRequired;
        [source enumerateSubstringsInRange:NSMakeRange(0, source.length) options:flags
                                usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
            (void)enclosing;
            NSUInteger n = direct ? range.length : folded(part, lower).length;
            if (n > (length - i) / 2) { *stop = YES; return; }
            for (NSUInteger j = 0; j < n; j++) {
                out[i++] = range.location;
                out[i++] = NSMaxRange(range);
            }
        }];
        return i == length;
    }
}

// Unicode categories match the literal and ICU whole-word rules.
uint64_t dp_find_category(uint32_t c) {
    if (c < 128) {
        if (c >= 'a' && c <= 'z') return 2;
        if (c >= 'A' && c <= 'Z') return 3;
        if (c == '_') return 4;
        return c >= '0' && c <= '9';
    }
    static NSRegularExpression *classes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        classes = [NSRegularExpression regularExpressionWithPattern:
            @"(\\p{Ll})|(\\p{Lu})|(\\p{Pc})|[\\p{L}\\p{M}\\p{N}]" options:0 error:NULL];
    });
    NSString *text = [[NSString alloc] initWithBytes:&c length:sizeof c encoding:NSUTF32LittleEndianStringEncoding];
    NSTextCheckingResult *match = [classes firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match) return 0;
    for (NSUInteger i = 1; i <= 3; i++) if ([match rangeAtIndex:i].length) return i + 1;
    return 1;
}

static NSRegularExpression *compile(const uint8_t *bytes, size_t count, bool exact) {
    static NSCache<NSString *, NSRegularExpression *> *patterns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        patterns = [NSCache new];
        patterns.countLimit = 32;
    });
    NSString *pattern = string(bytes, count);
    NSString *key = [(exact ? @"s" : @"i") stringByAppendingString:pattern];
    NSRegularExpression *regex = [patterns objectForKey:key];
    if (regex) return regex;
    NSRegularExpressionOptions flags = NSRegularExpressionAnchorsMatchLines;
    if (!exact) flags |= NSRegularExpressionCaseInsensitive;
    regex = [NSRegularExpression regularExpressionWithPattern:pattern options:flags error:NULL];
    if (regex) [patterns setObject:regex forKey:key];
    return regex;
}

bool dp_find_valid(const uint8_t *pattern, size_t count, bool exact) {
    return compile(pattern, count, exact) != nil;
}

// Stop inside ICU backtracking as well as between matches. Return the count of
// nonempty ranges, with a separate flag for a zero-width match.
uint64_t dp_find_matches(const uint8_t *pattern, size_t length, bool exact, uint64_t deadline,
                         const uint8_t *bytes, size_t count, uint64_t skip, uint64_t *out, size_t capacity) {
    @autoreleasepool {
        NSRegularExpression *regex = compile(pattern, length, exact);
        if (!regex || capacity < 3) return UINT64_MAX;
        NSString *source = string(bytes, count);
        __block size_t i = 1;
        __block uint64_t remaining = skip;
        __block bool failed = false;
        out[0] = 0;
        [regex enumerateMatchesInString:source
                                options:NSMatchingReportProgress | NSMatchingReportCompletion
                                  range:NSMakeRange(0, source.length)
                             usingBlock:^(NSTextCheckingResult *result, NSMatchingFlags flags, BOOL *stop) {
            if ((flags & NSMatchingInternalError) || dp_find_clock() >= deadline || dp_find_task_cancelled()) {
                failed = true;
                *stop = YES;
                return;
            }
            if (!result) return;
            if (!result.range.length) { out[0] = 1; return; }
            // Keep the full source range for lookbehind and line anchors on later pages.
            if (remaining) { remaining--; return; }
            NSRange range = [source rangeOfComposedCharacterSequencesForRange:result.range];
            out[i++] = range.location;
            out[i++] = range.length;
            if (capacity - i < 2) *stop = YES;
        }];
        return failed ? UINT64_MAX : (i - 1) / 2;
    }
}
