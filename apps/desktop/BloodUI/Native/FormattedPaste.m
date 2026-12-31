#import "PasteParagraphs.h"
#import "MarkdownCode.h"
#import "PasteLinks.h"
#import "FormattedPaste.h"

static NSString *jsonString(NSDictionary *object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

static HGInlineStyleMask marksForAttributes(NSDictionary *attrs) {
    NSInlinePresentationIntent intent = [attrs[NSInlinePresentationIntentAttributeName] unsignedIntegerValue];
    NSFont *font = attrs[NSFontAttributeName];
    NSFontDescriptorSymbolicTraits traits = font.fontDescriptor.symbolicTraits;
    HGInlineStyleMask marks = 0;
    if ((intent & NSInlinePresentationIntentStronglyEmphasized) || (traits & NSFontDescriptorTraitBold)) marks |= HGStyleBold;
    if ((intent & NSInlinePresentationIntentEmphasized) || (traits & NSFontDescriptorTraitItalic)) marks |= HGStyleItalic;
    if ((intent & NSInlinePresentationIntentStrikethrough) || [attrs[NSStrikethroughStyleAttributeName] integerValue])
        marks |= HGStyleStrikethrough;
    if (intent & NSInlinePresentationIntentCode) marks |= HGStyleInlineCode;
    return marks;
}

static NSArray *fileRuns(NSAttributedString *text, NSUInteger budget,
                         NSMutableDictionary<NSString *, NSURL *> *references, BOOL requireFileScheme) {
    __block NSMutableArray *runs = [NSMutableArray array];
    __block NSString *previous = nil;
    [text enumerateAttributesInRange:NSMakeRange(0, text.length) options:0
                         usingBlock:^(NSDictionary *attrs, NSRange range, BOOL *stop) {
        HGInlineStyleMask marks = marksForAttributes(attrs);
        id link = attrs[NSLinkAttributeName];
        NSString *href = [link isKindOfClass:NSURL.class] ? [link absoluteString] : link;
        if (![href isKindOfClass:NSString.class]) href = nil;
        if (!HGPasteWebLink(href)) {
            BOOL ignored = requireFileScheme && [href hasPrefix:@"/"];
            NSURL *url = ignored ? nil : HGPasteFileURL(href);
            href = nil;
            if (url) {
                // A change of weight inside a label keeps its reference.
                // Separate occurrences can be reconnected independently.
                href = previous && [references[previous] isEqual:url] ? previous : nil;
                if (!href) {
                    href = [@"dotbeam-local:" stringByAppendingString:NSUUID.UUID.UUIDString.lowercaseString];
                    references[href] = url;
                }
            }
        }
        previous = href;
        if (!marks && !href) return;
        if (runs.count >= budget || [href lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 2048) {
            runs = nil;
            *stop = YES;
            return;
        }
        NSDictionary *style = href ? @{@"marks":@(marks), @"href":href} : @{@"marks":@(marks)};
        [runs addObject:@{@"range":@[@(range.location), @(range.length)], @"style":style}];
    }];
    return runs;
}

static NSArray<NSNumber *> *headingStyles(void) {
    static NSArray *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = @[@(HGStyleHeading1), @(HGStyleHeading2), @(HGStyleHeading3),
                   @(HGStyleHeading4), @(HGStyleHeading5), @(HGStyleHeading6)];
    });
    return styles;
}

@interface HGFormattedPaste ()
@property(nonatomic) BOOL requireFileScheme;
@end

@implementation HGFormattedPaste {
    NSMutableDictionary<NSString *, NSURL *> *_references;
    NSMutableArray<NSDictionary *> *_rows;
    NSMutableDictionary<NSNumber *, NSAttributedString *> *_pending;
    NSString *_selectionText;
    NSMutableDictionary<NSNumber *, NSString *> *_htmlIndents;
    NSMutableDictionary *_formatting;
    NSMutableArray<NSNumber *> *_path;
    NSMutableArray<NSNumber *> *_headings;
    BOOL _hasFormatting;
    BOOL _invalid;
    NSUInteger _units;
    NSUInteger _runCount;
}

- (instancetype)init {
    if ((self = [super init])) {
        _references = [NSMutableDictionary dictionary];
        _rows = [NSMutableArray array];
        _formatting = [NSMutableDictionary dictionary];
        _path = [NSMutableArray array];
        _headings = [NSMutableArray array];
    }
    return self;
}

- (void)append:(NSAttributedString *)text style:(HGParagraphStyle)style
         depth:(NSUInteger)depth language:(NSString *)language {
    [self append:text style:style depth:depth language:language inList:NO];
}

- (void)append:(NSAttributedString *)text style:(HGParagraphStyle)style
         depth:(NSUInteger)depth language:(NSString *)language inList:(BOOL)inList {
    if (_invalid) return;
    static NSCharacterSet *disallowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
        [set removeCharactersInString:@"\t\n"];
        [set addCharactersInRange:NSMakeRange(127, 33)];
        [set addCharactersInRange:NSMakeRange(0xe000, 0x1900)];
        [set addCharactersInString:@"\u2028\u2029"];
        disallowed = set;
    });
    if (_rows.count >= 4096 || text.length > 2 * 1024 * 1024 - _units ||
        [text.string rangeOfCharacterFromSet:disallowed].location != NSNotFound ||
        (style != HGStyleCodeBlock && [text.string containsString:@"\n"])) {
        _invalid = YES;
        return;
    }
    _units += text.length;
    NSUInteger rank = [headingStyles() indexOfObject:@(style)];
    if (!text.length && style == HGStyleBody) {
        // Preserve intentional gaps in a section without making them parents.
        depth = _headings.count;
    } else if (!inList && rank != NSNotFound && text.length) {
        while (_headings.count && _headings.lastObject.unsignedIntegerValue >= rank) [_headings removeLastObject];
        depth = _headings.count;
        [_headings addObject:@(rank)];
    } else {
        NSAssert(_headings.count <= _path.count, @"Missing section parent");
        depth = _headings.count + MIN(depth, _path.count - _headings.count);
    }
    [_path removeObjectsInRange:NSMakeRange(depth, _path.count - depth)];
    NSNumber *rowID = @(_rows.count + 1);
    NSMutableDictionary *row = [@{@"id":rowID, @"parent":_path.lastObject ?: @0,
                                  @"text":text.string, @"style":@(style)} mutableCopy];
    if (style == HGStyleCodeBlock) {
        NSString *key = language.lowercaseString;
        if (key.length && [key rangeOfString:@"^[a-z0-9][a-z0-9_-]{0,31}\\z" options:NSRegularExpressionSearch].location == 0)
            row[@"language"] = key;
    } else {
        NSArray *runs = fileRuns(text, 16384 - _runCount, _references, self.requireFileScheme);
        if (!runs) { _invalid = YES; return; }
        _runCount += runs.count;
        if (runs.count) _formatting[rowID.stringValue] = runs;
    }
    if (depth || style != HGStyleBody || _formatting.count) _hasFormatting = YES;
    [_rows addObject:row];
    if (text.length || style != HGStyleBody) [_path addObject:rowID];
}

- (NSDictionary<NSString *, NSURL *> *)localLinks {
    return [_references copy];
}

- (BOOL)hasFormatting { return _hasFormatting; }

- (void)appendRich:(NSAttributedString *)text style:(HGParagraphStyle)style depth:(NSUInteger)depth inList:(BOOL)inList {
    if (_invalid) return;
    if ([text.string containsString:@"]("] || [text.string containsString:@"]\\("]) {
        if (!_pending) _pending = [NSMutableDictionary dictionary];
        _pending[@(_rows.count)] = text;
        text = [[NSAttributedString alloc] initWithString:text.string];
    }
    [self append:text style:style depth:depth language:nil inList:inList];
}

// A browser collapses leading spaces for display. Keep their original
// width only for determining whether a list's code fence has ended.
- (void)noteHTMLIndent:(NSString *)indent {
    if (_invalid || !indent.length) return;
    if (!_htmlIndents) _htmlIndents = [NSMutableDictionary dictionary];
    _htmlIndents[@(_rows.count)] = indent;
}

// HTML and RTF arrive one paragraph at a time. Resolve fences over the full
// selection before converting any Markdown-shaped links within those rows.
- (void)finishRich {
    if (_invalid || !_pending.count) return;
    _selectionText = self.plainText;
    NSMutableArray *lines = [NSMutableArray arrayWithCapacity:_rows.count];
    for (NSDictionary *row in _rows) {
        [lines addObject:[row[@"style"] isEqual:@(HGStyleCodeBlock)] ? @"" : row[@"text"]];
    }
    NSMutableArray *layout = _htmlIndents.count ? [lines mutableCopy] : lines;
    for (NSNumber *row in _htmlIndents) {
        NSUInteger index = row.unsignedIntegerValue;
        layout[index] = [_htmlIndents[row] stringByAppendingString:lines[index]];
    }
    NSDictionary *blocks = HGMarkdownCodeBlocks(layout, HGMarkdownPrefix(), NO);
    NSDictionary *paragraphs = HGResolvePasteParagraphs(lines, blocks, HGPasteRichText, _pending, self);
    if (self.blockedLocalPaste) return;
    NSUInteger protectedEnd = 0;
    for (NSUInteger i = 0; i < lines.count; i++) {
        HGPasteParagraph *paragraph = paragraphs[@(i)];
        if (paragraph) {
            protectedEnd = paragraph.end + 1;
            for (NSUInteger j = i; j < protectedEnd; j++) {
                if (_pending[@(j)]) _pending[@(j)] = paragraph.rows[j - i];
            }
        }
        HGMarkdownCode *block = blocks[@(i)];
        if (block) protectedEnd = block.end + 1;
        NSAttributedString *text = _pending[@(i)];
        if (!text) continue;
        if (i >= protectedEnd) {
            BOOL confirm = NO;
            text = HGInlinePasteLinks(text, HGPasteRichText, &confirm);
            if (HGVisibleLocalToken(text, NO)) {
                self.blockedLocalPaste = YES;
                return;
            }
            if (confirm) self.needsConfirmation = YES;
        }
        NSMutableDictionary *row = [_rows[i] mutableCopy];
        row[@"text"] = text.string;
        _rows[i] = row;
        NSArray *runs = fileRuns(text, 16384 - _runCount, _references, self.requireFileScheme);
        if (!runs) { _invalid = YES; return; }
        _runCount += runs.count;
        if (runs.count) {
            _formatting[[row[@"id"] stringValue]] = runs;
            _hasFormatting = YES;
        }
    }
    _pending = nil;
}

- (NSString *)selectionText {
    return _invalid ? @"" : _selectionText ?: self.plainText;
}

- (BOOL)endsWithEmptyBody {
    NSDictionary *last = _rows.lastObject;
    return _rows.count > 1 && [last[@"style"] isEqual:@(HGStyleBody)] && [last[@"text"] isEqual:@""];
}

- (NSString *)plainText {
    if (_invalid) return @"";
    return [[_rows valueForKey:@"text"] componentsJoinedByString:@"\n"];
}

- (NSAttributedString *)preview {
    NSAssert(!_invalid, @"Cannot preview an invalid clip");
    NSMutableAttributedString *result = [NSMutableAttributedString new];
    NSDictionary *style = @{NSForegroundColorAttributeName:NSColor.linkColor,
                            NSUnderlineStyleAttributeName:@(NSUnderlineStyleSingle)};
    for (NSDictionary *row in _rows) {
        if ([row[@"id"] unsignedIntegerValue] > 1) {
            [result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
        }
        NSUInteger offset = result.length;
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:row[@"text"]]];
        for (NSDictionary *run in _formatting[[row[@"id"] stringValue]]) {
            if (!run[@"style"][@"href"]) continue;
            NSArray *range = run[@"range"];
            NSRange span = NSMakeRange(offset + [range[0] unsignedIntegerValue], [range[1] unsignedIntegerValue]);
            [result addAttributes:style range:span];
        }
    }
    return result;
}

- (NSString *)clip {
    if (self.blockedLocalPaste || _invalid || !_units) return nil;
    // Only the trailing separators belong outside the final section.
    NSMutableArray *rows = [_rows mutableCopy];
    for (NSUInteger i = rows.count; i > 0; i--) {
        NSMutableDictionary *row = [rows[i - 1] mutableCopy];
        if (![row[@"style"] isEqual:@(HGStyleBody)] || ![row[@"text"] isEqual:@""]) break;
        row[@"parent"] = @0;
        rows[i - 1] = row;
    }
    NSMutableDictionary *doc = [@{@"version":_formatting.count ? @3 : @2, @"rows":rows} mutableCopy];
    if (_formatting.count) doc[@"formatting"] = _formatting;
    NSString *document = jsonString(doc);
    return document ? jsonString(@{@"version":@1, @"rows":@NO, @"external":@YES, @"document":document}) : nil;
}
@end

static HGParagraphStyle rtfStyle(NSParagraphStyle *paragraph) {
    NSInteger level = paragraph.headerLevel;
    if (level > 0 && (NSUInteger)level <= headingStyles().count)
        return headingStyles()[level - 1].unsignedLongLongValue;
    return paragraph.textLists.lastObject.isOrdered ? HGStyleNumbered : HGStyleBody;
}

static NSUInteger paragraphDepth(NSMutableArray<NSNumber *> *indents, CGFloat indent) {
    if (!isfinite(indent) || indent < 0) indent = 0;
    while (indents.count && indents.lastObject.doubleValue >= indent) [indents removeLastObject];
    [indents addObject:@(indent)];
    return indents.count - 1;
}

HGFormattedPaste *HGRTFPaste(NSData *data) {
    if (!data.length) return nil;
    NSAttributedString *text = [[NSAttributedString alloc] initWithRTF:data documentAttributes:nil];
    if (!text.length || text.length > 2 * 1024 * 1024 || text.containsAttachments) return nil;
    HGFormattedPaste *paste = [HGFormattedPaste new];
    paste.requireFileScheme = YES;
    NSMutableArray *indents = [NSMutableArray array];
    __block NSUInteger lines = 0;
    [text.string enumerateSubstringsInRange:NSMakeRange(0, text.length)
                                   options:NSStringEnumerationByLines | NSStringEnumerationSubstringNotRequired
                                usingBlock:^(NSString *line, NSRange range, NSRange enclosing, BOOL *stop) {
        (void)line;
        if (++lines > 4096) { *stop = YES; return; }
        NSParagraphStyle *paragraph = [text attribute:NSParagraphStyleAttributeName atIndex:range.location effectiveRange:nil];
        NSUInteger lists = paragraph.textLists.count;
        HGParagraphStyle style = range.length ? rtfStyle(paragraph) : HGStyleBody;
        NSUInteger depth = 0;
        if (!range.length || lists || style != HGStyleBody) {
            [indents removeAllObjects];
            if (lists) depth = lists - 1;
        } else {
            // The first paragraph's left margin establishes the local baseline.
            depth = paragraphDepth(indents, paragraph.headIndent);
        }
        // AppKit normally consumes RTF listtext itself. Do not remove an
        // unmarked paragraph's first character merely because a list exists.
        NSAttributedString *body = [text attributedSubstringFromRange:range];
        if (lists && [body.string hasPrefix:@"\t"]) {
            NSRange marker = [body.string rangeOfString:@"^\\t(?:[•◦▪]|[0-9]+[.)])\\t(?=\\S)" options:NSRegularExpressionSearch];
            if (marker.length) body = [body attributedSubstringFromRange:NSMakeRange(marker.length, body.length - marker.length)];
        }
        [paste appendRich:body style:style depth:depth inList:lists != 0];
        if (NSMaxRange(enclosing) == text.length && enclosing.length > range.length) {
            [paste append:[[NSAttributedString alloc] initWithString:@""] style:HGStyleBody depth:0 language:nil];
        }
    }];
    if (lines > 4096) return nil;
    [paste finishRich];
    return paste;
}
