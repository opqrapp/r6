#import "PasteLinkScanner.h"
#import "MarkdownCode.h"
#import "PasteLinks.h"
#import "PasteboardText.h"
#import "FormattedPaste.h"

static NSArray<NSPasteboardType> *markdownTypes(void) {
    return @[@"net.daringfireball.markdown", @"public.markdown", @"text/markdown"];
}

NSPasteboardType const HGOutlineType = @"com.opqrapp.pado.rich-text";

static NSPasteboardType const HGOutlinePlainType = @"com.opqrapp.pado.outline-plain";

NSPasteboardItem *HGCopiedTextItem(NSString *text, NSString *rich, NSString *markdown) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    if (!text || ![item setString:markdown ?: text forType:NSPasteboardTypeString]) return nil;
    if (markdown && ![item setString:markdown forType:markdownTypes().firstObject]) return nil;
    if (rich.length && markdown && ![markdown isEqual:text] && ![item setString:text forType:HGOutlinePlainType]) return nil;
    if (rich.length && ![item setString:rich forType:HGOutlineType]) return nil;
    return item;
}

// Row paste needs tab indentation and code paste needs the original characters.
NSString *HGOutlinePlainText(NSArray<NSPasteboardItem *> *items) {
    if (items.count != 1) return nil;
    NSPasteboardItem *item = items.firstObject;
    if (![item.types containsObject:HGOutlineType] || [item.types containsObject:NSPasteboardTypeFileURL] ||
        ![item.types containsObject:markdownTypes().firstObject]) return nil;
    return [item stringForType:HGOutlinePlainType];
}

BOOL HGHasFormattedText(NSArray<NSPasteboardType> *types) {
    for (NSPasteboardType type in markdownTypes()) {
        if ([types containsObject:type]) return YES;
    }
    return [types containsObject:NSPasteboardTypeHTML] || [types containsObject:NSPasteboardTypeRTF];
}

// A browser may provide more HTML than the user's selection. Only accept a
// formatted rendition of the same text, allowing for list markers and spacing.
static NSString *comparable(NSString *text, BOOL listMarkers) {
    NSString *result = text;
    if (listMarkers) {
        result = [result stringByReplacingOccurrencesOfString:@"(?m)^[ \\t]*(?:[•◦▪]|[0-9]+[.)])[ \\t]+"
            withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, result.length)];
    }
    result = [result stringByReplacingOccurrencesOfString:@"[ \t\u00a0]+" withString:@" "
        options:NSRegularExpressionSearch range:NSMakeRange(0, result.length)];
    // Browsers can expose a paragraph gap as two newlines in the plain flavor.
    result = [result stringByReplacingOccurrencesOfString:@" *\n[ \n]*" withString:@"\n"
        options:NSRegularExpressionSearch range:NSMakeRange(0, result.length)];
    return [result stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

static NSUInteger trailingBreaks(NSString *text) {
    NSUInteger end = text.length;
    while (end && [text characterAtIndex:end - 1] == '\n') end--;
    return text.length - end;
}

// A final paragraph break protects the next row during selection replacement.
// A soft newline inside a code block is not a paragraph boundary.
static BOOL matchSelection(HGFormattedPaste *rich, NSString *plain, NSString *rendered) {
    if (!plain.length) return YES;
    NSString *normalized = [[plain stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                        stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    NSUInteger wanted = trailingBreaks(normalized);
    NSUInteger existing = trailingBreaks(rendered);
    if (existing > wanted || wanted >= 4096) return NO;
    NSString *prefix = [normalized substringToIndex:normalized.length - (wanted - existing)];
    if (![prefix isEqual:rendered]) {
        NSString *body = comparable(rendered, NO);
        if (![comparable(prefix, NO) isEqual:body] && ![comparable(prefix, YES) isEqual:body]) return NO;
    }
    for (NSUInteger i = existing; i < wanted; i++) {
        [rich append:[[NSAttributedString alloc] initWithString:@""] style:HGStyleBody depth:0 language:nil];
    }
    return !wanted || rich.endsWithEmptyBody;
}

static HGFormattedPaste *readPaste(NSPasteboardItem *item, NSString **plain) {
    // Bound the synchronous import. Oversized selections keep the plain path.
    const NSUInteger limit = 2 * 1024 * 1024;
    NSString *text = [item stringForType:NSPasteboardTypeString];
    *plain = text;
    if ([item.types containsObject:NSPasteboardTypeFileURL] ||
        [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > limit) return nil;
    for (NSPasteboardType markdown in markdownTypes()) {
        if (![item.types containsObject:markdown]) continue;
        NSString *source = [item stringForType:markdown];
        if (source.length && [source lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= limit) {
            if (!text.length) *plain = source;
            HGFormattedPaste *markdownPaste = HGMarkdownPaste(source, YES);
            if (markdownPaste || [source containsString:@"]\\("]) return markdownPaste;
        }
    }
    for (NSPasteboardType type in @[NSPasteboardTypeHTML, NSPasteboardTypeRTF]) {
        NSData *data = [item dataForType:type];
        if (!data.length || data.length > limit) continue;
        HGFormattedPaste *rich = [type isEqual:NSPasteboardTypeHTML] ? HGHTMLPaste(data) : HGRTFPaste(data);
        NSString *rendered = rich.selectionText;
        if (!rendered.length || !matchSelection(rich, text, rendered)) continue;
        if (!(*plain).length) *plain = rendered;
        if (rich.blockedLocalPaste || rich.hasFormatting) return rich;
    }
    return HGMarkdownPaste(text, NO);
}

@implementation HGExternalPaste
@end

static BOOL explicitSource(NSPasteboardItem *item, NSString *text) {
    for (NSPasteboardType type in markdownTypes()) {
        if ([item.types containsObject:type] && [[item stringForType:type] isEqual:text]) return YES;
    }
    return NO;
}

HGExternalPaste *HGReadExternalPaste(NSPasteboardItem *item) {
    NSString *plain = nil;
    HGFormattedPaste *paste = readPaste(item, &plain);
    HGExternalPaste *result = [HGExternalPaste new];
    result.plain = plain;
    result.clip = paste.clip;
    result.rendered = result.clip ? paste.plainText : plain;
    result.localLinks = paste.localLinks ?: @{};
    if (!result.clip && ![item.types containsObject:NSPasteboardTypeFileURL]) {
        BOOL explicitMarkdown = explicitSource(item, plain);
        result.blockedLocalPaste = paste.blockedLocalPaste || result.localLinks.count || HGHasLocalPasteCandidate(plain, explicitMarkdown);
    }
    if (paste.blockedLocalPaste) result.localLinks = @{};
    result.needsConfirmation = result.clip && result.localLinks.count && paste.needsConfirmation;
    if (result.needsConfirmation) result.preview = paste.preview;
    return result;
}

NSString *HGExternalClip(NSPasteboardItem *item, NSString **plain) {
    HGExternalPaste *result = HGReadExternalPaste(item);
    *plain = result.plain;
    return result.localLinks.count ? nil : result.clip;
}

// AppKit inserts a newline between string items. Check both the delivered
// text and the individual sources: an unfinished fence in one item must
// not authorize a path in a later item.
HGExternalPaste *HGGuardPlainPaste(NSArray<NSPasteboardItem *> *items, NSString *text) {
    if (!text.length) return nil;
    if (items.count == 1 && [items.firstObject.types containsObject:NSPasteboardTypeFileURL]) return nil;
    BOOL candidate = HGHasLocalPasteCandidate(text, explicitSource(items.count == 1 ? items.firstObject : nil, text));
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    BOOL convertible = items.count > 1 && items.count <= 4096 &&
        [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 2 * 1024 * 1024;
    if (items.count > 1) {
        for (NSPasteboardItem *item in items) {
            NSString *part = [item stringForType:NSPasteboardTypeString];
            if (!part || [item.types containsObject:NSPasteboardTypeFileURL] || HGHasFormattedText(item.types)) {
                convertible = NO;
            }
            if (part) {
                if (HGHasLocalPasteCandidate(part, explicitSource(item, part))) candidate = YES;
                [parts addObject:part];
            }
        }
        // A delimiter or URL can itself be split across two items.
        if (HGHasLocalPasteCandidate([parts componentsJoinedByString:@""], NO)) candidate = YES;
    }
    if (!candidate) return nil;
    HGExternalPaste *result = [HGExternalPaste new];
    result.plain = text;
    result.blockedLocalPaste = YES;
    result.localLinks = @{};
    if (!convertible || ![[parts componentsJoinedByString:@"\n"] isEqual:text]) return result;

    // A code span can straddle the separator inserted by AppKit.
    NSIndexSet *code = HGPasteCodeSpans(text);
    if (code.count) {
        NSUInteger boundary = 0;
        for (NSString *part in parts) {
            boundary += part.length;
            if ([code containsIndex:boundary]) return result;
            boundary++;
        }
    }

    // Preserve all other characters, including list markers and whitespace.
    // Ambiguous code boundaries require an explicit plain-text decision.
    HGFormattedPaste *paste = [HGFormattedPaste new];
    NSMutableArray *converted = [NSMutableArray arrayWithCapacity:parts.count];
    NSUInteger rows = 0;
    for (NSString *part in parts) {
        NSString *normalized = [part stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        NSArray *lines = [normalized componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
        if (lines.count > 4096 - rows) return result;
        rows += lines.count;
        if (HGMarkdownCodeBlocks(lines, HGMarkdownPrefix(), NO).count ||
            (lines.count > 1 && [part containsString:@"`"])) return result;
        NSMutableArray *labels = [NSMutableArray arrayWithCapacity:lines.count];
        for (NSString *line in lines) {
            NSAttributedString *raw = [[NSAttributedString alloc] initWithString:line];
            BOOL confirm = NO;
            NSAttributedString *body = HGInlinePasteLinks(raw, HGPastePlainText, &confirm);
            if (HGVisibleLocalToken(body, NO)) return result;
            [paste append:body style:HGStyleBody depth:0 language:nil];
            [labels addObject:body.string];
        }
        [converted addObject:[labels componentsJoinedByString:@"\n"]];
    }
    if (HGHasLocalPasteCandidate([converted componentsJoinedByString:@""], NO) ||
        HGHasLocalPasteCandidate(paste.plainText, NO)) return result;
    NSString *clip = paste.clip;
    if (!clip || !paste.localLinks.count) return result;
    result.blockedLocalPaste = NO;
    result.needsConfirmation = YES;
    result.clip = clip;
    result.rendered = paste.plainText;
    result.preview = paste.preview;
    result.localLinks = paste.localLinks;
    return result;
}
