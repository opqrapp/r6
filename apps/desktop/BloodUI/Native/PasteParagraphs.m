#import "PasteParagraphs.h"
#import "PasteLinkScanner.h"

@implementation HGPasteParagraph
@end

void HGEachPasteParagraph(NSArray<NSString *> *lines, NSDictionary<NSNumber *, HGMarkdownCode *> *blocks,
                          void (^visit)(NSRange range, NSString *source)) {
    NSUInteger start = 0;
    for (NSUInteger i = 0; i <= lines.count; i++) {
        HGMarkdownCode *block = blocks[@(i)];
        if (i < lines.count && !block &&
            [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) continue;
        if (i > start) {
            NSRange range = NSMakeRange(start, i - start);
            visit(range, [[lines subarrayWithRange:range] componentsJoinedByString:@"\n"]);
        }
        if (block) i = block.end;
        start = i + 1;
    }
}

// Only remove soft breaks inside recognized local destinations. The
// existing outline parser still owns headings, list depth and emphasis.
NSArray<NSString *> *HGJoinPasteDestinations(NSArray<NSString *> *lines,
    NSDictionary<NSNumber *, HGMarkdownCode *> *blocks, BOOL explicitMarkdown) {
    if (lines.count < 2) return lines;
    NSMutableIndexSet *joins = [NSMutableIndexSet indexSet];
    HGEachPasteParagraph(lines, blocks, ^(NSRange range, NSString *source) {
        if (range.length < 2 || ![source containsString:@"]"]) return;
        NSMutableIndexSet *soft = [NSMutableIndexSet indexSet];
        HGScanPasteLinks(source, ^(HGPasteLink token, NSString *target) {
            if (token.image || (explicitMarkdown && token.escaped) || !HGPasteFileURL(target)) return;
            NSUInteger start = NSMaxRange(token.label);
            [soft addIndexesInRange:NSMakeRange(start, NSMaxRange(token.range) - start)];
        });
        NSUInteger offset = 0;
        for (NSUInteger i = range.location; i + 1 < NSMaxRange(range); i++) {
            offset += lines[i].length;
            if ([soft containsIndex:offset]) [joins addIndex:i];
            offset++;
        }
    });
    if (!joins.count) return lines;
    NSMutableArray *joined = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSUInteger i = 0; i < lines.count; i++) {
        if ([joins containsIndex:i]) continue;
        NSArray *part = [lines subarrayWithRange:NSMakeRange(start, i - start + 1)];
        [joined addObject:[part componentsJoinedByString:@" "]];
        start = i + 1;
    }
    return joined;
}

static NSIndexSet *affectedRows(NSArray<NSString *> *lines, NSRange range, NSString *source) {
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    NSMutableIndexSet *syntax = [NSMutableIndexSet indexSet];
    NSIndexSet *code = HGPasteCodeSpans(source);
    if (code) [syntax addIndexes:code];
    HGScanPasteLinks(source, ^(HGPasteLink token, NSString *target) {
        if (!token.image && HGPasteFileURL(target)) [syntax addIndexesInRange:token.range];
    });
    NSUInteger offset = 0;
    for (NSUInteger i = range.location; i + 1 < NSMaxRange(range); i++) {
        offset += lines[i].length;
        if ([syntax containsIndex:offset] ||
            [lines[i] rangeOfString:@"\\]\\\\?\\([ \\t]*$" options:NSRegularExpressionSearch].length) {
            [rows addIndexesInRange:NSMakeRange(i, 2)];
        }
        offset++;
    }
    return rows;
}

static NSArray *splitRows(NSAttributedString *text) {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger start = 0; start <= text.length;) {
        NSRange rest = NSMakeRange(start, text.length - start);
        NSRange br = [text.string rangeOfString:@"\n" options:0 range:rest];
        NSUInteger end = br.length ? br.location : text.length;
        [rows addObject:[text attributedSubstringFromRange:NSMakeRange(start, end - start)]];
        start = end + 1;
    }
    return rows;
}

// Only paragraphs with syntax crossing a row boundary need this pass.
// Keep ordinary row and outline parsing unchanged everywhere else.
NSDictionary<NSNumber *, HGPasteParagraph *> *HGResolvePasteParagraphs(NSArray<NSString *> *lines,
    NSDictionary<NSNumber *, HGMarkdownCode *> *blocks, HGPasteSyntax syntax,
    NSDictionary<NSNumber *, NSAttributedString *> *rich, HGFormattedPaste *paste) {
    if (lines.count < 2) return @{};
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSMutableIndexSet *affected = [NSMutableIndexSet indexSet];
    HGEachPasteParagraph(lines, blocks, ^(NSRange range, NSString *source) {
        if (range.length > 1 && [source containsString:@"]"]) {
            [affected addIndexes:affectedRows(lines, range, source)];
        }
    });
    [affected enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        (void)stop;
        NSMutableAttributedString *input = [NSMutableAttributedString new];
        for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
            if (i > range.location) [input appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
            [input appendAttributedString:rich[@(i)] ?: [[NSAttributedString alloc] initWithString:lines[i]]];
        }
        BOOL confirm = NO;
        NSAttributedString *body = HGInlinePasteLinks(input, syntax, &confirm);
        if (HGVisibleLocalToken(body, syntax == HGPasteMarkdown)) {
            paste.blockedLocalPaste = YES;
            return;
        }
        if (confirm) paste.needsConfirmation = YES;
        HGPasteParagraph *paragraph = [HGPasteParagraph new];
        paragraph.end = NSMaxRange(range) - 1;
        paragraph.rows = splitRows(body);
        if (rich && paragraph.rows.count != range.length) {
            // Merging rich paragraphs would discard their independent styles.
            paste.blockedLocalPaste = YES;
            return;
        }
        result[@(range.location)] = paragraph;
    }];
    return result;
}
