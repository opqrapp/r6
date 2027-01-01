#import "PasteLinkScanner.h"

// Match equal-length backtick runs. A single backtick inside a longer
// span is literal. Index runs first so unmatched openers do not rescan.
NSIndexSet *HGPasteCodeSpans(NSString *source) {
    if (![source containsString:@"`"]) return nil;
    NSMutableDictionary<NSNumber *, NSNumber *> *next = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *ends = [NSMutableDictionary dictionary];
    for (NSUInteger end = source.length; end;) {
        NSUInteger start = end - 1;
        if ([source characterAtIndex:start] == '`') {
            while (start && [source characterAtIndex:start - 1] == '`') start--;
            NSNumber *width = @(end - start);
            if (next[width]) ends[@(start)] = next[width];
            next[width] = @(end);
        }
        end = start;
    }
    NSMutableIndexSet *spans = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < source.length; i++) {
        unichar c = [source characterAtIndex:i];
        if (c == '\\') { i++; continue; }
        if (c != '`') continue;
        NSUInteger end = [ends[@(i)] unsignedIntegerValue];
        if (end) {
            [spans addIndexesInRange:NSMakeRange(i, end - i)];
            i = end - 1;
        }
    }
    return spans;
}

static NSUInteger spaces(NSString *s, NSUInteger i, NSUInteger end) {
    while (i < end && ([s characterAtIndex:i] == ' ' || [s characterAtIndex:i] == '\t' || [s characterAtIndex:i] == '\n')) i++;
    return i;
}

// A failed destination must not scan an unbounded suffix for every label.
static NSUInteger destination(NSString *s, NSUInteger start, NSRange *rawTarget, NSString **target) {
    NSUInteger end = MIN(start + 16384, s.length);
    NSUInteger i = spaces(s, start, end);
    BOOL angle = i < end && [s characterAtIndex:i] == '<';
    if (angle) i++;
    NSUInteger first = i, depth = 0;
    for (; i < end; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\' && i + 1 < end) { i++; continue; }
        if (c == '<') return 0;
        if (angle) {
            if (c == '>') break;
        } else {
            if (c == '>' || [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:c]) break;
            if (c == '(') depth++;
            if (c == ')') {
                if (!depth) break;
                depth--;
            }
        }
    }
    if (i == first || i >= end || depth) return 0;
    *rawTarget = NSMakeRange(first, i - first);
    NSString *raw = [s substringWithRange:*rawTarget];
    if (angle) i++;
    NSUInteger after = spaces(s, i, end);
    if (after >= end) return 0;
    unichar quote = [s characterAtIndex:after];
    if (after > i && (quote == '"' || quote == '\'' || quote == '(')) {
        unichar close = quote == '(' ? ')' : quote;
        for (after++; after < end; after++) {
            unichar c = [s characterAtIndex:after];
            if (c == close) break;
            if (c == '\\') after++;
        }
        after = spaces(s, after + 1, end);
    }
    if (after >= end || [s characterAtIndex:after] != ')') return 0;
    *target = [[raw stringByReplacingOccurrencesOfString:@"\\(" withString:@"("]
                    stringByReplacingOccurrencesOfString:@"\\)" withString:@")"];
    return after + 1;
}

void HGScanPasteLinks(NSString *source, void (^visit)(HGPasteLink token, NSString *target)) {
    NSIndexSet *code = HGPasteCodeSpans(source);
    NSUInteger openings[128], depth = 0;
    for (NSUInteger i = 0; i < source.length; i++) {
        if ([code containsIndex:i]) continue;
        unichar c = [source characterAtIndex:i];
        if (c == '\\') { i++; continue; }
        if (c == '[') {
            if (depth < 128) openings[depth] = i;
            depth++;
            continue;
        }
        if (c != ']' || !depth) continue;
        if (--depth >= 128) continue;
        NSUInteger open = openings[depth];
        if (i == open + 1 || i + 1 == source.length) continue;
        BOOL escaped = [source characterAtIndex:i + 1] == '\\';
        NSUInteger paren = i + 1 + escaped;
        if (paren >= source.length || [source characterAtIndex:paren] != '(') continue;
        NSString *target = nil;
        NSRange rawTarget;
        NSUInteger end = destination(source, paren + 1, &rawTarget, &target);
        if (!end) continue;
        BOOL image = open && [source characterAtIndex:open - 1] == '!';
        NSUInteger start = open - image;
        visit((HGPasteLink){NSMakeRange(start, end - start), NSMakeRange(open + 1, i - open - 1),
                            rawTarget, escaped, image}, target);
        depth = 0;
        i = end - 1;
    }
}
