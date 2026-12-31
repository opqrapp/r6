#import "MarkdownCode.h"

@implementation HGMarkdownCode
@end

NSRegularExpression *HGMarkdownPrefix(void) {
    return [NSRegularExpression regularExpressionWithPattern:
        @"^([ \\t]*)(?:(#{1,6}|>)|(?:([-*+•◦▪]|[0-9]{1,9}[.)])[ \\t]+)?(\\[[ xX]?\\])|([-*+•◦▪]|[0-9]{1,9}[.)]))[ \\t]+(?=\\S)"
        options:0 error:nil];
}

// Strip only the enclosing quote markers. A further '>' inside a fence is code.
static NSUInteger quotePrefix(NSString *line, NSUInteger limit, NSUInteger *depth) {
    NSUInteger start = 0;
    *depth = 0;
    while (*depth < limit) {
        NSUInteger i = start;
        while (i < line.length && i - start < 3 && [line characterAtIndex:i] == ' ') i++;
        if (i == line.length || [line characterAtIndex:i] != '>') break;
        start = i + 1;
        if (start < line.length && [line characterAtIndex:start] == ' ') start++;
        (*depth)++;
    }
    return start;
}

static NSString *insideQuote(NSString *line, NSUInteger depth) {
    if (!depth) return line;
    NSUInteger count;
    NSUInteger start = quotePrefix(line, depth, &count);
    return count == depth ? [line substringFromIndex:start] : nil;
}

static NSRange fenceRun(NSString *line) {
    NSUInteger start = 0;
    while (start < line.length && ([line characterAtIndex:start] == ' ' || [line characterAtIndex:start] == '\t')) start++;
    if (line.length - start < 3) return NSMakeRange(0, 0);
    unichar marker = [line characterAtIndex:start];
    if (marker != '`' && marker != '~') return NSMakeRange(0, 0);
    NSUInteger end = start + 1;
    while (end < line.length && [line characterAtIndex:end] == marker) end++;
    return NSMakeRange(start, end - start >= 3 ? end - start : 0);
}

static BOOL ambiguousIndent(NSString *line, NSRange fence, NSUInteger column) {
    return fence.location > column + 3 || [[line substringToIndex:fence.location] containsString:@"\t"];
}

static NSUInteger indentEnd(NSString *line, NSUInteger required) {
    NSUInteger width = 0;
    for (NSUInteger i = 0; i < line.length; i++) {
        unichar c = [line characterAtIndex:i];
        if (c == ' ') width++;
        else if (c == '\t') width += 4 - width % 4;
        else break;
        if (width >= required) return i + 1;
    }
    return NSNotFound;
}

// Backticks in a backtick fence's info string make the opener invalid.
// Inline parsing can still recognize a code span and the text following it.
static NSRange openingRun(NSString *line) {
    NSRange run = fenceRun(line);
    if (run.length && [line characterAtIndex:run.location] == '`' &&
        [[line substringFromIndex:NSMaxRange(run)] containsString:@"`"]) return NSMakeRange(0, 0);
    return run;
}

static HGMarkdownCode *fencedCode(NSArray<NSString *> *lines, NSUInteger index, NSUInteger quotes,
                                  NSString *line, NSRange open, NSUInteger column) {
    unichar mark = [line characterAtIndex:open.location];
    NSString *suffix = [line substringFromIndex:NSMaxRange(open)];
    HGMarkdownCode *block = [HGMarkdownCode new];
    block.end = index;
    block.verbatim = YES;
    BOOL ambiguous = ambiguousIndent(line, open, column);
    // Some rich sources flatten the whole fenced example to column
    // zero. Preserve that case only if a matching closer is present.
    BOOL flattened = NO;
    NSMutableArray *body = [NSMutableArray array];
    for (NSUInteger i = index + 1; i < lines.count; i++) {
        NSString *candidate = insideQuote(lines[i], quotes);
        if (!candidate) break;
        BOOL blank = ![candidate stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length;
        if (column && !blank && indentEnd(candidate, column) == NSNotFound) {
            if (i == index + 1) flattened = YES;
            if (!flattened) break;
        }
        if (flattened && blank) break;
        if (!flattened) block.end = i;
        NSRange close = fenceRun(candidate);
        if (close.length >= open.length &&
            [candidate characterAtIndex:close.location] == mark) {
            NSString *tail = [candidate substringFromIndex:NSMaxRange(close)];
            if (![tail stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
                if (ambiguous) return block;
                if (ambiguousIndent(candidate, close, column)) {
                    [body addObject:candidate];
                    continue;
                }
                block.end = i;
                block.verbatim = NO;
                block.text = [body componentsJoinedByString:@"\n"];
                block.language = [suffix stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                return block;
            }
        }
        [body addObject:candidate];
    }
    return block;
}

static HGMarkdownCode *indentedCode(NSArray<NSString *> *lines, NSUInteger index, NSUInteger quotes,
                                    NSUInteger column) {
    NSMutableArray *body = [NSMutableArray array];
    HGMarkdownCode *block = [HGMarkdownCode new];
    block.indent = column;
    for (NSUInteger i = index; i < lines.count; i++) {
        NSString *line = insideQuote(lines[i], quotes);
        if (!line) break;
        if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) continue;
        NSUInteger start = indentEnd(line, column + 4);
        if (start == NSNotFound) break;
        while (body.count < i - index) [body addObject:@""];
        [body addObject:[line substringFromIndex:start]];
        block.end = i;
    }
    block.text = [body componentsJoinedByString:@"\n"];
    return block;
}

// Numbered outlines, indent detection and formatting must skip the same ranges.
NSDictionary<NSNumber *, HGMarkdownCode *> *HGMarkdownCodeBlocks(NSArray<NSString *> *lines,
    NSRegularExpression *prefix, BOOL explicitMarkdown) {
    NSMutableDictionary *blocks = [NSMutableDictionary dictionary];
    NSUInteger listColumn = 0, previousQuotes = 0;
    BOOL paragraphStart = YES;
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSUInteger quotes;
        NSUInteger start = quotePrefix(lines[i], NSUIntegerMax, &quotes);
        NSString *line = [lines[i] substringFromIndex:start];
        if (quotes != previousQuotes) {
            listColumn = 0;
            paragraphStart = YES;
            previousQuotes = quotes;
        }
        if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
            paragraphStart = YES;
            continue;
        }
        if (listColumn && indentEnd(line, listColumn) == NSNotFound) listColumn = 0;
        HGMarkdownCode *block = nil;
        if (explicitMarkdown && paragraphStart && !openingRun(line).length &&
            indentEnd(line, listColumn + 4) != NSNotFound) {
            block = indentedCode(lines, i, quotes, listColumn);
        } else {
            NSTextCheckingResult *item = [prefix firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
            BOOL list = item && [item rangeAtIndex:2].location == NSNotFound;
            NSString *content = list ? [line substringFromIndex:item.range.length] : line;
            NSRange open = openingRun(content);
            if (!open.length) {
                if (list) listColumn = item.range.length;
                paragraphStart = item && !list;
                continue;
            }
            block = fencedCode(lines, i, quotes, content, open, list ? item.range.length : listColumn);
            block.indent = list ? [item rangeAtIndex:1].length : open.location;
        }
        blocks[@(i)] = block;
        i = block.end;
        paragraphStart = YES;
    }
    return blocks;
}
