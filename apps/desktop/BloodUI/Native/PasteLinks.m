#import "PasteParagraphs.h"
#import "PasteLinkScanner.h"
#import "MarkdownCode.h"
#import "PasteLinks.h"
#import <AppKit/AppKit.h>
#import <sys/syslimits.h>

static BOOL validWebText(NSString *text) {
    return text.length && ![text rangeOfString:@"[\\x00-\\x1f\\x7f-\\x9f\\s\\\\]"
                                     options:NSRegularExpressionSearch].length;
}

// Match Editor/links.blood before NSURL can repair a malformed escape or
// discard an empty port. A rejected token must not invalidate other runs.
BOOL HGPasteWebLink(NSString *target) {
    if (!target.length || [target lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 2048) return NO;
    NSString *lower = target.lowercaseString;
    NSUInteger start = [lower hasPrefix:@"https://"] ? 8 : [lower hasPrefix:@"http://"] ? 7 : 0;
    if (!start || !validWebText(target) ||
        [target rangeOfString:@"%(?![0-9a-fA-F]{2})" options:NSRegularExpressionSearch].length) return NO;

    NSRange rest = NSMakeRange(start, target.length - start);
    NSRange end = [target rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]
                                          options:0 range:rest];
    if (end.length) rest.length = end.location - start;
    NSString *host = [target substringWithRange:rest];
    // Go net/url rejects escaped ASCII in hosts (except %25). Keep
    // non-ASCII hosts and IPv6 literals, including their optional ports.
    if (!host.length || [host rangeOfString:@"[<>@|{}^`\"]|%(?!25)[0-7]"
                                  options:NSRegularExpressionSearch].length ||
        ([host containsString:@"%"] && !validWebText(host.stringByRemovingPercentEncoding))) return NO;
    NSURL *url = [NSURL URLWithString:target];
    if (!url.host.length || url.user || url.password) return NO;

    NSUInteger port = [host rangeOfString:@":"].location;
    if ([host hasPrefix:@"["]) {
        NSRange close = [host rangeOfString:@"]"];
        if (!close.length || close.location <= 1 || [[host substringFromIndex:1] containsString:@"["]) return NO;
        port = NSMaxRange(close);
    } else if ([host containsString:@"["] || [host containsString:@"]"]) return NO;
    if (!port) return NO;
    if (port == NSNotFound || port == host.length) return YES;
    if ([host characterAtIndex:port] != ':') return NO;
    NSString *digits = [host substringFromIndex:port + 1];
    return [digits rangeOfString:@"^[0-9]+\\z" options:NSRegularExpressionSearch].length &&
        digits.integerValue > 0 && digits.integerValue <= 65535;
}

// Decode exactly once without checking existence, resolving symlinks or
// touching a mounted volume during paste.
NSURL *HGPasteFileURL(NSString *target) {
    if (!target.length || target.length > 3 * PATH_MAX) return nil;
    BOOL file = [target.lowercaseString hasPrefix:@"file:///"];
    if (!file && ![target hasPrefix:@"/"]) return nil;
    NSString *raw = file ? [target substringFromIndex:@"file://".length] : target;
    if ([raw rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#"]].length ||
        [raw.lowercaseString containsString:@"%2f"]) return nil;
    NSString *path = raw.stringByRemovingPercentEncoding;
    if (path.length < 2 || [path lengthOfBytesUsingEncoding:NSUTF8StringEncoding] >= PATH_MAX ||
        [path rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].length ||
        [path containsString:@"//"] || [path containsString:@"\\"] ||
        [path rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length ||
        [path.pathComponents containsObject:@".."] || [path.pathComponents containsObject:@"."]) return nil;
    if (!file && ![path hasPrefix:[NSHomeDirectory() stringByAppendingString:@"/"]]) return nil;
    return [NSURL fileURLWithPath:path isDirectory:[path hasSuffix:@"/"]];
}

// Deliberately independent of the label and destination parser. Even if
// the label was malformed, a surviving local destination needs review.
static BOOL hasCandidate(NSString *line, BOOL explicitMarkdown, NSAttributedString *text, BOOL checkCode) {
    if (![line containsString:@"]("] && ![line containsString:@"]\\("]) return NO;
    NSIndexSet *code = checkCode ? HGPasteCodeSpans(line) : nil;
    NSString *home = [NSHomeDirectory() stringByAppendingString:@"/"];
    NSUInteger imageDepth = 0;
    for (NSUInteger i = 0; i + 1 < line.length; i++) {
        if ([code containsIndex:i]) continue;
        unichar c = [line characterAtIndex:i];
        if (c == '[' && (imageDepth || (i && [line characterAtIndex:i - 1] == '!'))) imageDepth++;
        if (c != ']') continue;
        if (imageDepth && --imageDepth == 0) continue;
        BOOL escaped = [line characterAtIndex:i + 1] == '\\';
        if (escaped && explicitMarkdown) continue;
        NSUInteger start = i + 1 + escaped;
        if (start >= line.length || [line characterAtIndex:start] != '(') continue;
        start++;
        while (start < line.length && [NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[line characterAtIndex:start]]) start++;
        if (start < line.length && [line characterAtIndex:start] == '<') start++;
        if (start >= line.length) continue;
        NSRange rest = NSMakeRange(start, line.length - start);
        if (![line rangeOfString:@"file:///" options:NSAnchoredSearch | NSCaseInsensitiveSearch range:rest].length &&
            ![line rangeOfString:home options:NSAnchoredSearch range:rest].length) continue;
        NSUInteger marks = [[text attribute:NSInlinePresentationIntentAttributeName atIndex:start effectiveRange:nil] unsignedIntegerValue];
        if ((marks & NSInlinePresentationIntentCode) &&
            ([[text attribute:NSInlinePresentationIntentAttributeName atIndex:i effectiveRange:nil] unsignedIntegerValue] &
             NSInlinePresentationIntentCode)) continue;
        // Keep invalid, unsupported paths literal as before.
        NSRange stop = [line rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@")> \t\r\n"]
                                            options:0 range:rest];
        if (stop.length && stop.location > start) {
            NSString *raw = [line substringWithRange:NSMakeRange(start, stop.location - start)];
            if (!HGPasteFileURL(raw) && ![raw containsString:@"\\"]) continue;
        }
        return YES;
    }
    return NO;
}

// Check completed rows too. Other formatting can produce a valid clip
// even when a conflicting anchor prevented consumption of a local token.
BOOL HGVisibleLocalToken(NSAttributedString *text, BOOL explicitMarkdown) {
    if (![text.string containsString:@"]("] && ![text.string containsString:@"]\\("]) return NO;
    return hasCandidate(text.string, explicitMarkdown, text, YES);
}

// Last guard before an unsuccessful import falls back to the original text.
// For oversized input avoid building an unbounded array of lines.
BOOL HGHasLocalPasteCandidate(NSString *source, BOOL explicitMarkdown) {
    if (![source containsString:@"]("] && ![source containsString:@"]\\("]) return NO;
    NSString *normalized = [source stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    NSCharacterSet *breaks = NSCharacterSet.newlineCharacterSet;
    NSUInteger count = 1;
    for (NSUInteger i = 0; i < normalized.length; i++) {
        if ([breaks characterIsMember:[normalized characterAtIndex:i]]) count++;
        if (count > 4096 || normalized.length > 2 * 1024 * 1024) {
            // At the import limit do not build a paragraph tree. Err on
            // the side of asking before inserting a potential path.
            return hasCandidate(normalized, explicitMarkdown, nil, NO);
        }
    }
    NSArray *lines = [normalized componentsSeparatedByCharactersInSet:breaks];
    NSDictionary *blocks = HGMarkdownCodeBlocks(lines, HGMarkdownPrefix(), explicitMarkdown);
    __block BOOL found = NO;
    HGEachPasteParagraph(lines, blocks, ^(NSRange range, NSString *body) {
        (void)range;
        if (!found && hasCandidate(body, explicitMarkdown, nil, YES)) found = YES;
    });
    return found;
}

// A real anchor or code span protects only the text it covers.
static BOOL protectedRange(NSAttributedString *text, HGPasteLink match, NSURL *file) {
    __block BOOL found = NO;
    [text enumerateAttributesInRange:match.range options:0 usingBlock:^(NSDictionary *attrs, NSRange span, BOOL *stop) {
        NSUInteger marks = [attrs[NSInlinePresentationIntentAttributeName] unsignedIntegerValue];
        id link = attrs[NSLinkAttributeName];
        NSString *href = [link isKindOfClass:NSURL.class] ? [link absoluteString] : link;
        BOOL sameFile = file && [href isKindOfClass:NSString.class] && [HGPasteFileURL(href) isEqual:file];
        BOOL codeOutsideLabel = (marks & NSInlinePresentationIntentCode) &&
            NSIntersectionRange(span, match.label).length != span.length;
        if ((link && !sameFile) || codeOutsideLabel) {
            found = YES;
            *stop = YES;
        }
    }];
    return found;
}

static NSAttributedString *linkLabel(NSAttributedString *body) {
    if ([body.string containsString:@"`"] || [body.string containsString:@"\\"]) {
        NSAttributedStringMarkdownParsingOptions *options = [NSAttributedStringMarkdownParsingOptions new];
        options.interpretedSyntax = NSAttributedStringMarkdownInterpretedSyntaxInlineOnlyPreservingWhitespace;
        NSMutableAttributedString *inner = [[[NSAttributedString alloc] initWithMarkdownString:body.string
            options:options baseURL:nil error:nil] mutableCopy];
        if (inner.length) {
            NSDictionary *attrs = [body attributesAtIndex:0 effectiveRange:nil];
            if (attrs[NSFontAttributeName]) [inner addAttribute:NSFontAttributeName value:attrs[NSFontAttributeName]
                range:NSMakeRange(0, inner.length)];
            NSUInteger outer = [attrs[NSInlinePresentationIntentAttributeName] unsignedIntegerValue];
            if (outer) {
                [inner enumerateAttribute:NSInlinePresentationIntentAttributeName inRange:NSMakeRange(0, inner.length)
                    options:0 usingBlock:^(NSNumber *value, NSRange span, BOOL *stop) {
                        (void)stop;
                        [inner addAttribute:NSInlinePresentationIntentAttributeName value:@(outer | value.unsignedIntegerValue) range:span];
                    }];
            }
            body = inner;
        }
    }
    return body;
}

// Rich text and lines rejected by the full Markdown parser keep their
// surrounding content exactly. Only replace complete, recognized tokens.
NSAttributedString *HGInlinePasteLinks(NSAttributedString *text, HGPasteSyntax syntax, BOOL *confirm) {
    NSString *source = text.string;
    if (![source containsString:@"]("] && ![source containsString:@"]\\("]) return text;
    NSMutableAttributedString *result = [NSMutableAttributedString new];
    __block NSUInteger cursor = 0;
    HGScanPasteLinks(source, ^(HGPasteLink match, NSString *target) {
        if (match.image) return;
        BOOL escaped = match.escaped;
        NSURL *file = HGPasteFileURL(target);
        if (escaped && (!file || syntax == HGPasteMarkdown)) return;
        if (!file && !HGPasteWebLink(target)) return;
        if (syntax == HGPasteRichText && protectedRange(text, match, file)) return;
        if (escaped) *confirm = YES;
        NSRange prefix = NSMakeRange(cursor, match.range.location - cursor);
        [result appendAttributedString:[text attributedSubstringFromRange:prefix]];
        NSRange label = match.label;
        NSUInteger offset = result.length;
        NSAttributedString *body = linkLabel([text attributedSubstringFromRange:label]);
        [result appendAttributedString:body];
        [result addAttribute:NSLinkAttributeName value:file.absoluteString ?: target range:NSMakeRange(offset, body.length)];
        cursor = NSMaxRange(match.range);
    });
    if (!cursor) return text;
    [result appendAttributedString:[text attributedSubstringFromRange:NSMakeRange(cursor, text.length - cursor)]];
    return result;
}

// Protect unsupported tokens individually. Otherwise Foundation removes
// their targets, or one unsupported link forces a whole line to plain text.
NSString *HGPreparePasteLinks(NSString *source, BOOL explicitMarkdown, BOOL *confirm, NSMutableArray<NSString *> *literals) {
    if ([source containsString:@"\ue000"]) return source;
    if (![source containsString:@"]("] && ![source containsString:@"]\\("]) return source;
    NSMutableString *result = [NSMutableString string];
    __block NSUInteger cursor = 0;
    HGScanPasteLinks(source, ^(HGPasteLink match, NSString *target) {
        BOOL escaped = match.escaped;
        BOOL image = match.image;
        if (!image && !escaped && HGPasteWebLink(target)) return;
        NSURL *file = image ? nil : HGPasteFileURL(target);
        [result appendString:[source substringWithRange:NSMakeRange(cursor, match.range.location - cursor)]];
        NSString *token = [source substringWithRange:match.range];
        if (file && (!escaped || !explicitMarkdown)) {
            // Foundation may escape an existing %20 again when the destination also contains Unicode.
            NSString *raw = [source substringWithRange:match.rawTarget];
            NSCharacterSet *ascii = [NSCharacterSet characterSetWithRange:NSMakeRange(0, 128)];
            NSString *encoded = [raw stringByAddingPercentEncodingWithAllowedCharacters:ascii];
            // The visible-token guard must still recognize a percent-encoded home directory.
            if ([raw hasPrefix:@"/"] && encoded) encoded = [@"file://" stringByAppendingString:encoded];
            NSRange range = NSMakeRange(match.rawTarget.location - match.range.location, match.rawTarget.length);
            token = [token stringByReplacingCharactersInRange:range withString:encoded ?: raw];
            if (escaped) {
                *confirm = YES;
                NSRange slash = NSMakeRange(NSMaxRange(match.label) + 1 - match.range.location, 1);
                token = [token stringByReplacingCharactersInRange:slash withString:@""];
            }
            [result appendString:token];
        } else {
            [literals addObject:token];
            [result appendString:@"\ue000"];
        }
        cursor = NSMaxRange(match.range);
    });
    if (!cursor) return source;
    [result appendString:[source substringFromIndex:cursor]];
    return result;
}

NSAttributedString *HGRestorePasteLinks(NSAttributedString *parsed, NSArray<NSString *> *literals) {
    if (!literals.count) return parsed;
    NSMutableAttributedString *output = [NSMutableAttributedString new];
    NSUInteger cursor = 0;
    for (NSString *token in literals) {
        NSRange marker = [parsed.string rangeOfString:@"\ue000" options:NSLiteralSearch
                                               range:NSMakeRange(cursor, parsed.length - cursor)];
        if (!marker.length) return nil;
        NSRange prefix = NSMakeRange(cursor, marker.location - cursor);
        [output appendAttributedString:[parsed attributedSubstringFromRange:prefix]];
        [output appendAttributedString:[[NSAttributedString alloc] initWithString:token]];
        cursor = NSMaxRange(marker);
    }
    [output appendAttributedString:[parsed attributedSubstringFromRange:NSMakeRange(cursor, parsed.length - cursor)]];
    return output;
}
