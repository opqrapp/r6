#import "PasteParagraphs.h"
#import "PasteLinks.h"
#import "FormattedPaste.h"

static BOOL matches(NSString *text, NSString *pattern) {
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static NSAttributedString *literal(NSString *text) {
    return [[NSAttributedString alloc] initWithString:text];
}

// Foundation drops emphasis inside a link label. Only restore attributes
// when the separately parsed label agrees with the displayed link text.
static NSAttributedString *restoreLinkMarks(NSString *source, NSAttributedString *parsed,
                                            NSAttributedStringMarkdownParsingOptions *options) {
    if (![source containsString:@"]("]) return parsed;
    NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:@"\\[([^\\[\\]]+)\\]\\("
                                                                           options:0 error:nil];
    NSMutableAttributedString *output = [parsed mutableCopy];
    __block NSUInteger cursor = 0;
    [parsed enumerateAttribute:NSLinkAttributeName inRange:NSMakeRange(0, parsed.length) options:0
                    usingBlock:^(id link, NSRange range, BOOL *stop) {
        if (!link) return;
        NSTextCheckingResult *match = [pattern firstMatchInString:source options:0
                                                           range:NSMakeRange(cursor, source.length - cursor)];
        if (!match) { *stop = YES; return; }
        cursor = NSMaxRange(match.range);
        NSString *label = [source substringWithRange:[match rangeAtIndex:1]];
        NSAttributedString *inner = [[NSAttributedString alloc] initWithMarkdownString:label options:options
                                                                              baseURL:nil error:nil];
        if (![inner.string isEqual:[parsed.string substringWithRange:range]]) return;
        NSUInteger outer = [[parsed attribute:NSInlinePresentationIntentAttributeName atIndex:range.location
                               effectiveRange:nil] unsignedIntegerValue];
        [inner enumerateAttribute:NSInlinePresentationIntentAttributeName inRange:NSMakeRange(0, inner.length) options:0
                       usingBlock:^(NSNumber *intent, NSRange local, BOOL *done) {
            (void)done;
            local.location += range.location;
            if (intent) [output addAttribute:NSInlinePresentationIntentAttributeName
                                       value:@(intent.unsignedIntegerValue | outer) range:local];
        }];
    }];
    return output;
}

static BOOL keepsBareURLs(NSString *source, NSString *rendered) {
    if (![source containsString:@"://"] || [source isEqual:rendered]) return YES;
    NSRegularExpression *urls = [NSRegularExpression regularExpressionWithPattern:@"(?<!\\]\\()https?://\\S+"
                                                                         options:NSRegularExpressionCaseInsensitive error:nil];
    __block NSUInteger cursor = 0;
    __block BOOL kept = YES;
    [urls enumerateMatchesInString:source options:0 range:NSMakeRange(0, source.length)
                       usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        (void)flags;
        NSString *url = [source substringWithRange:match.range];
        NSRange found = [rendered rangeOfString:url options:NSLiteralSearch
                                          range:NSMakeRange(cursor, rendered.length - cursor)];
        if (found.location == NSNotFound) { kept = NO; *stop = YES; return; }
        cursor = NSMaxRange(found);
    }];
    return kept;
}

// A single interior star can close Korean emphasis before a particle.
// Escape only chains such as a*b*c, leaving code and URL contents alone.
static NSString *protectProducts(NSString *text) {
    if (![text containsString:@"*"]) return text;
    NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:
        @"`+[^`]*`+|https?://\\S+|(?<![\\p{L}\\d*])([\\p{L}\\d]+(?:\\*[\\p{L}\\d]+){2,})"
        options:NSRegularExpressionCaseInsensitive error:nil];
    NSMutableString *result = [NSMutableString string];
    __block NSUInteger cursor = 0;
    [pattern enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length)
                           usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        (void)flags;
        (void)stop;
        if ([match rangeAtIndex:1].location == NSNotFound) return;
        [result appendString:[text substringWithRange:NSMakeRange(cursor, match.range.location - cursor)]];
        NSString *product = [text substringWithRange:match.range];
        [result appendString:[product stringByReplacingOccurrencesOfString:@"*" withString:@"\\*"]];
        cursor = NSMaxRange(match.range);
    }];
    if (!cursor) return text;
    [result appendString:[text substringFromIndex:cursor]];
    return result;
}

// Foundation also decodes entities, images, angle autolinks and lone tildes.
// Avoid rewriting unsupported syntax in a line that happens to contain markup.
static NSAttributedString *parsedInlineText(NSString *text, BOOL explicitMarkdown, HGFormattedPaste *paste) {
    if ([text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"*_~`["]].location == NSNotFound)
        return nil;
    BOOL confirm = NO;
    NSMutableArray *literals = [NSMutableArray array];
    NSString *prepared = HGPreparePasteLinks(text, explicitMarkdown, &confirm, literals);
    if (matches(prepared, @"!\\[|&(?:#\\w+|[a-zA-Z]+);|<[^<>]+>") ||
        (!explicitMarkdown && (matches(prepared, @"(?<!~)~(?!~)") || [prepared containsString:@"\\"])))
        return nil;
    NSAttributedStringMarkdownParsingOptions *options = [NSAttributedStringMarkdownParsingOptions new];
    options.interpretedSyntax = NSAttributedStringMarkdownInterpretedSyntaxInlineOnlyPreservingWhitespace;
    NSString *source = explicitMarkdown ? prepared : protectProducts(prepared);
    NSAttributedString *result = [[NSAttributedString alloc] initWithMarkdownString:source options:options
                                                                            baseURL:nil error:nil];
    if (!result.length) return nil;
    result = HGRestorePasteLinks(restoreLinkMarks(prepared, result, options), literals);
    if (!result || !keepsBareURLs(text, result.string)) return nil;
    __block BOOL supported = YES;
    [result enumerateAttributesInRange:NSMakeRange(0, result.length) options:0
                           usingBlock:^(NSDictionary *attrs, NSRange range, BOOL *stop) {
        (void)range;
        NSURL *url = attrs[NSLinkAttributeName];
        if (attrs[NSImageURLAttributeName] ||
            (url && !HGPasteWebLink(url.absoluteString) && !HGPasteFileURL(url.absoluteString))) {
            supported = NO;
            *stop = YES;
        }
    }];
    if (!supported) return nil;
    if (confirm) paste.needsConfirmation = YES;
    return result;
}


static NSAttributedString *inlineText(NSString *text, BOOL explicitMarkdown, HGFormattedPaste *paste) {
    NSAttributedString *parsed = parsedInlineText(text, explicitMarkdown, paste);
    if (parsed && !HGVisibleLocalToken(parsed, explicitMarkdown)) return parsed;
    BOOL confirm = NO;
    HGPasteSyntax syntax = explicitMarkdown ? HGPasteMarkdown : HGPastePlainText;
    NSAttributedString *result = HGInlinePasteLinks(literal(text), syntax, &confirm);
    if (HGVisibleLocalToken(result, explicitMarkdown)) paste.blockedLocalPaste = YES;
    if (confirm) paste.needsConfirmation = YES;
    return result;
}

static HGParagraphStyle blockStyle(NSString *marker) {
    static NSDictionary *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = @{@"#":@(HGStyleHeading1), @"##":@(HGStyleHeading2), @"###":@(HGStyleHeading3),
                   @"####":@(HGStyleHeading4), @"#####":@(HGStyleHeading5), @"######":@(HGStyleHeading6),
                   @">":@(HGStyleQuote), @"[ ]":@(HGStyleTodo), @"[]":@(HGStyleTodo), @"[x]":@(HGStyleCompleted)};
    });
    if ([marker hasSuffix:@"."] || [marker hasSuffix:@")"]) return HGStyleNumbered;
    return [styles[marker.lowercaseString] unsignedLongLongValue];
}

static NSUInteger listDepth(NSMutableArray<NSNumber *> *indents, NSUInteger indent) {
    while (indents.count && indents.lastObject.unsignedIntegerValue >= indent) [indents removeLastObject];
    [indents addObject:@(indent)];
    return indents.count - 1;
}

#import "MarkdownCode.h"

// Dotted outlines keep their labels. A child must name the still-open parent,
// so "1. A / 2. B / 1.1 C" cannot silently file C under B.
static NSDictionary<NSNumber *, NSNumber *> *numberedSections(NSArray<NSString *> *lines, NSDictionary<NSNumber *, HGMarkdownCode *> *fences) {
    NSRegularExpression *label = [NSRegularExpression regularExpressionWithPattern:
        @"^([0-9]{1,3}(?:\\.[0-9]{1,3}){0,7})\\.?[ \\t]+(?=\\S)" options:0 error:nil];
    NSMutableDictionary *depths = [NSMutableDictionary dictionary];
    NSMutableArray *path = [NSMutableArray array];
    BOOL nested = NO;
    for (NSUInteger i = 0; i < lines.count; i++) {
        if (fences[@(i)]) { i = fences[@(i)].end; continue; }
        NSString *line = lines[i];
        if ([line hasPrefix:@"#"]) [path removeAllObjects];
        NSTextCheckingResult *match = [label firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (!match) continue;
        NSString *number = [line substringWithRange:[match rangeAtIndex:1]];
        NSArray *parts = [number componentsSeparatedByString:@"."];
        NSUInteger depth = parts.count - 1;
        while (path.count > depth) [path removeLastObject];
        if (depth && ![path isEqualToArray:[parts subarrayWithRange:NSMakeRange(0, depth)]]) {
            [path removeAllObjects];
            depths[@(i)] = @0;
            continue;
        }
        [path addObject:parts.lastObject];
        depths[@(i)] = @(depth);
        if (depth) nested = YES;
    }
    return nested ? depths : nil;
}

// A single two-space offset is often alignment. Require a repeated step
// before treating it as an outline. Tabs and four spaces already indent in r6.
static BOOL usesIndentedText(NSArray<NSString *> *lines, NSRegularExpression *prefix, NSDictionary<NSNumber *, HGMarkdownCode *> *fences) {
    BOOL parent = NO;
    NSUInteger offsets = 0;
    for (NSUInteger i = 0; i < lines.count; i++) {
        if (fences[@(i)]) { i = fences[@(i)].end; continue; }
        NSString *line = lines[i];
        if (!line.length) continue;
        if (![line hasPrefix:@" "] && ![line hasPrefix:@"\t"]) parent = YES;
        if (!parent || !([line hasPrefix:@"  "] || [line hasPrefix:@"\t"])) continue;
        if ([prefix firstMatchInString:line options:0 range:NSMakeRange(0, line.length)]) continue;
        if ([line hasPrefix:@"\t"] || [line hasPrefix:@"    "]) return YES;
        if ([line hasPrefix:@"  "] && ![line hasPrefix:@"   "] && ++offsets >= 2) return YES;
    }
    return NO;
}

HGFormattedPaste *HGMarkdownPaste(NSString *text, BOOL explicitMarkdown) {
    if (!text.length) return nil;
    // Match Core/utf16.normalize, including VT, FF, NEL and Unicode line/paragraph separators.
    NSString *normalized = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    NSArray<NSString *> *lines = [normalized componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    if (lines.count > 4096) return nil;
    NSRegularExpression *prefix = HGMarkdownPrefix();
    NSDictionary<NSNumber *, HGMarkdownCode *> *fences = HGMarkdownCodeBlocks(lines, prefix, explicitMarkdown);
    NSArray *joined = HGJoinPasteDestinations(lines, fences, explicitMarkdown);
    if (joined != lines) {
        lines = joined;
        fences = HGMarkdownCodeBlocks(lines, prefix, explicitMarkdown);
    }
    NSDictionary *sections = [normalized containsString:@"."] ? numberedSections(lines, fences) : nil;
    BOOL indented = usesIndentedText(lines, prefix, fences);
    HGFormattedPaste *paste = [HGFormattedPaste new];
    NSDictionary *paragraphs = HGResolvePasteParagraphs(lines, fences,
        explicitMarkdown ? HGPasteMarkdown : HGPastePlainText, nil, paste);
    if (paste.blockedLocalPaste) return paste;
    NSMutableArray<NSNumber *> *indents = [NSMutableArray array];
    NSUInteger lists = 0, section = 0;
    BOOL structured = sections.count > 0 || indented;
    BOOL strong = sections.count > 0;
    NSUInteger lastContent = lines.count;
    while (lastContent && ![lines[lastContent - 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length)
        lastContent--;
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = lines[i];
        if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
            if ((structured || lists) && i && i < lastContent) continue;
            [paste append:literal(line) style:HGStyleBody depth:0 language:nil];
            [indents removeAllObjects];
            continue;
        }
        HGPasteParagraph *paragraph = paragraphs[@(i)];
        if (paragraph) {
            for (NSAttributedString *body in paragraph.rows) {
                [paste append:body style:HGStyleBody depth:section language:nil];
            }
            [indents removeAllObjects];
            strong = YES;
            i = paragraph.end;
            continue;
        }
        HGMarkdownCode *code = fences[@(i)];
        if (code.verbatim) {
            // Preserve ambiguous delimiters and spacing without parsing links inside.
            for (NSUInteger j = i; j <= code.end; j++) {
                [paste append:literal(lines[j]) style:HGStyleBody depth:0 language:nil];
            }
            [indents removeAllObjects];
            i = code.end;
            continue;
        }
        if (code) {
            while (indents.count && indents.lastObject.unsignedIntegerValue >= code.indent) [indents removeLastObject];
            [paste append:literal(code.text) style:HGStyleCodeBlock depth:section + indents.count language:code.language];
            i = code.end;
            structured = YES;
            strong = YES;
            continue;
        }
        NSTextCheckingResult *match = [prefix firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (match && matches(line, @"^[ \\t]*[0-9]{4}\\.[ \\t]+[0-9]{1,2}\\.[ \\t]*[0-9]{1,2}\\b")) match = nil;
        HGParagraphStyle style = HGStyleBody;
        NSUInteger depth = section;
        // Setext headings use an underline. In ambiguous plain text, a line
        // of dashes alone may be a divider, so require other Markdown evidence.
        NSString *underline = i + 1 < lines.count ? lines[i + 1] : nil;
        if (!match && (([underline hasPrefix:@"==="] && matches(underline, @"^={3,}[ \\t]*$")) ||
            ((explicitMarkdown || structured) && [underline hasPrefix:@"---"] && matches(underline, @"^-{3,}[ \\t]*$")))) {
            style = [underline hasPrefix:@"="] ? HGStyleHeading1 : HGStyleHeading2;
            [indents removeAllObjects];
            section = 0;
            structured = YES;
            strong = YES;
            i++;
        } else if (sections[@(i)]) {
            [indents removeAllObjects];
            depth = [sections[@(i)] unsignedIntegerValue];
            section = depth + 1;
        } else if (match) {
            NSRange marker = [match rangeAtIndex:2];
            if (marker.location == NSNotFound) {
                NSRange task = [match rangeAtIndex:4];
                marker = task.location == NSNotFound ? [match rangeAtIndex:5] : task;
                NSString *indent = [line substringWithRange:[match rangeAtIndex:1]];
                depth += listDepth(indents, [indent stringByReplacingOccurrencesOfString:@"\t" withString:@"    "].length);
                lists++;
                if (task.location != NSNotFound) strong = YES;
            } else {
                if ([line characterAtIndex:marker.location] == '#') section = 0;
                [indents removeAllObjects];
                structured = YES;
                strong = YES;
            }
            style = blockStyle([line substringWithRange:marker]);
            line = [line substringFromIndex:NSMaxRange(match.range)];
        } else if (indented) {
            NSUInteger start = [line rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet.invertedSet].location;
            NSString *indent = [line substringToIndex:start];
            NSUInteger width = [indent stringByReplacingOccurrencesOfString:@"\t" withString:@"    "].length;
            depth += listDepth(indents, width < 2 ? 0 : width);
            if (width >= 2 && indents.count > 1) {
                strong = YES;
                line = [line substringFromIndex:start];
            }
        } else {
            [indents removeAllObjects];
        }
        NSAttributedString *body = inlineText(line, explicitMarkdown, paste);
        if (![body.string isEqual:line]) strong = YES;
        [paste append:body style:style depth:depth language:nil];
    }
    if (!strong && lists <= 1 && !(explicitMarkdown && lists)) return nil;
    return paste.plainText.length || paste.localLinks.count ? paste : nil;
}
