#import "PasteLinks.h"
#import "FormattedPaste.h"
#import <libxml/HTMLparser.h>

// Read the clipboard fragment as a tree. No web view, scripts or resource loads.
typedef struct {
    HGParagraphStyle paragraph;
    HGParagraphStyle list;
    NSUInteger lists;
    NSInlinePresentationIntent marks;
    NSString *link;
} HTMLStyle;

static NSString *property(xmlNode *node, const char *key) {
    xmlChar *value = xmlGetProp(node, BAD_CAST key);
    if (!value) return nil;
    NSString *text = @( (const char *)value );
    xmlFree(value);
    return text;
}

static BOOL applyCSS(NSString *css, HTMLStyle *style) {
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    for (NSString *declaration in [css.lowercaseString componentsSeparatedByString:@";"]) {
        NSRange colon = [declaration rangeOfString:@":"];
        if (!colon.length) continue;
        NSString *key = [[declaration substringToIndex:colon.location] stringByTrimmingCharactersInSet:spaces];
        NSString *value = [[declaration substringFromIndex:NSMaxRange(colon)] stringByTrimmingCharactersInSet:spaces];
        if (([key isEqual:@"display"] && [value isEqual:@"none"]) ||
            ([key isEqual:@"visibility"] && [value isEqual:@"hidden"])) return NO;
        if ([key isEqual:@"font-weight"]) {
            if ([value isEqual:@"bold"] || value.integerValue >= 600) style->marks |= NSInlinePresentationIntentStronglyEmphasized;
            if ([value isEqual:@"normal"] || [value isEqual:@"400"]) style->marks &= ~NSInlinePresentationIntentStronglyEmphasized;
        }
        if ([key isEqual:@"font-style"] && ([value isEqual:@"italic"] || [value isEqual:@"oblique"]))
            style->marks |= NSInlinePresentationIntentEmphasized;
        if ([key hasPrefix:@"text-decoration"] && [value containsString:@"line-through"])
            style->marks |= NSInlinePresentationIntentStrikethrough;
    }
    return YES;
}

@interface HGHTMLReader : NSObject
- (HGFormattedPaste *)read:(xmlNode *)root;
@end

@implementation HGHTMLReader {
    HGFormattedPaste *_result;
    NSURL *_webBase;
    NSMutableAttributedString *_line;
    HGParagraphStyle _paragraph;
    NSUInteger _depth;
    BOOL _inList;
    BOOL _space;
    BOOL _trailingBreak;
}

- (void)flush {
    if (_line.length) [_result appendRich:_line style:_paragraph depth:_depth inList:_inList];
    _line = [NSMutableAttributedString new];
    _space = NO;
}

- (void)text:(NSString *)text style:(HTMLStyle)style {
    NSString *joined = [text stringByReplacingOccurrencesOfString:@"[ \\t\\r\\n\\f]+" withString:@" "
        options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    NSString *body = [joined stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" "]];
    if (body.length) {
        _trailingBreak = NO;
        if (!_line.length) {
            NSUInteger indent = 0;
            while (indent < text.length && ([text characterAtIndex:indent] == ' ' || [text characterAtIndex:indent] == '\t')) indent++;
            if (indent) [_result noteHTMLIndent:[text substringToIndex:indent]];
            _paragraph = style.paragraph;
            _inList = style.lists > 0;
            _depth = style.lists ? style.lists - 1 : 0;
        } else if (_space || [joined hasPrefix:@" "]) {
            NSString *previous = [_line attribute:NSLinkAttributeName atIndex:_line.length - 1 effectiveRange:nil];
            NSDictionary *space = [previous isEqual:style.link] ? @{NSLinkAttributeName:previous} : nil;
            [_line appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:space]];
        }
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        if (style.marks) attributes[NSInlinePresentationIntentAttributeName] = @(style.marks);
        if (style.link.length) attributes[NSLinkAttributeName] = style.link;
        [_line appendAttributedString:[[NSAttributedString alloc] initWithString:body attributes:attributes]];
    }
    if (joined.length) _space = [joined hasSuffix:@" "];
}

- (BOOL)visit:(xmlNode *)node style:(HTMLStyle)style level:(NSUInteger)level {
    if (level > 64) return NO;
    if (node->type == XML_TEXT_NODE) {
        if (node->content) [self text:@( (const char *)node->content ) style:style];
        return YES;
    }
    if (node->type != XML_ELEMENT_NODE) return YES;
    NSString *tag = @( (const char *)node->name );
    if ([@[@"head", @"style", @"script", @"template", @"noscript"] containsObject:tag] ||
        xmlHasProp(node, BAD_CAST "hidden") || !applyCSS(property(node, "style"), &style)) return YES;
    if ([tag isEqual:@"br"]) {
        _trailingBreak = YES;
        if (!_line.length) {
            [_result append:_line style:style.paragraph depth:style.lists ? style.lists - 1 : 0
                   language:nil inList:style.lists > 0];
        }
        [self flush];
        return YES;
    }
    if ([tag isEqual:@"pre"]) {
        _trailingBreak = NO;
        [self flush];
        xmlChar *value = xmlNodeGetContent(node);
        if (!value) return NO;
        NSString *code = @( (const char *)value );
        xmlFree(value);
        if ([code hasSuffix:@"\n"]) code = [code substringToIndex:code.length - 1];
        [_result append:[[NSAttributedString alloc] initWithString:code] style:HGStyleCodeBlock
                  depth:style.lists ? style.lists - 1 : 0 language:nil];
        return YES;
    }
    static NSDictionary<NSString *, NSNumber *> *paragraphs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        paragraphs = @{@"h1": @(HGStyleHeading1), @"h2": @(HGStyleHeading2), @"h3": @(HGStyleHeading3),
                       @"h4": @(HGStyleHeading4), @"h5": @(HGStyleHeading5), @"h6": @(HGStyleHeading6),
                       @"blockquote": @(HGStyleQuote)};
    });
    NSNumber *paragraph = paragraphs[tag];
    BOOL list = [tag isEqual:@"ul"] || [tag isEqual:@"ol"];
    BOOL block = paragraph || list || [@[@"p", @"div", @"li", @"section", @"article", @"tr", @"figure"] containsObject:tag];
    if (block) [self flush];
    if (paragraph) style.paragraph = paragraph.unsignedLongLongValue;
    if (list) {
        style.lists++;
        style.list = [tag isEqual:@"ol"] ? HGStyleNumbered : HGStyleBody;
    }
    if ([tag isEqual:@"li"]) style.paragraph = style.list;
    if ([tag isEqual:@"a"]) {
        style.link = property(node, "href");
        if ([style.link hasPrefix:@"/"] && ![style.link hasPrefix:@"//"]) {
            if (_webBase) {
                style.link = [NSURL URLWithString:style.link relativeToURL:_webBase].absoluteString;
            } else if (HGPasteFileURL(style.link)) {
                _result.needsConfirmation = YES;
            }
        }
    }
    if ([tag isEqual:@"b"] || [tag isEqual:@"strong"]) style.marks |= NSInlinePresentationIntentStronglyEmphasized;
    if ([tag isEqual:@"i"] || [tag isEqual:@"em"]) style.marks |= NSInlinePresentationIntentEmphasized;
    if ([tag isEqual:@"s"] || [tag isEqual:@"strike"] || [tag isEqual:@"del"]) style.marks |= NSInlinePresentationIntentStrikethrough;
    if ([tag isEqual:@"code"] || [tag isEqual:@"kbd"]) style.marks |= NSInlinePresentationIntentCode;
    for (xmlNode *child = node->children; child; child = child->next) {
        if (![self visit:child style:style level:level + 1]) return NO;
    }
    if (block) [self flush];
    return YES;
}

- (HGFormattedPaste *)read:(xmlNode *)root {
    _result = [HGFormattedPaste new];
    for (xmlNode *node = root ? root->children : NULL; node; node = node->next) {
        if (!xmlStrEqual(node->name, BAD_CAST "head")) continue;
        for (xmlNode *child = node->children; child; child = child->next) {
            if (!xmlStrEqual(child->name, BAD_CAST "base")) continue;
            NSString *href = property(child, "href");
            if (HGPasteWebLink(href)) _webBase = [NSURL URLWithString:href];
            break;
        }
    }
    [self flush];
    if (!root || ![self visit:root style:(HTMLStyle){} level:0]) return nil;
    [self flush];
    if (_trailingBreak) [_result append:_line style:HGStyleBody depth:0 language:nil];
    [_result finishRich];
    return _result;
}
@end

HGFormattedPaste *HGHTMLPaste(NSData *data) {
    if (!data.length || data.length > INT_MAX) return nil;
    htmlDocPtr document = htmlReadMemory(data.bytes, (int)data.length, NULL, "UTF-8",
        HTML_PARSE_NONET | HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING);
    if (!document) return nil;
    HGFormattedPaste *result = [[HGHTMLReader new] read:xmlDocGetRootElement(document)];
    xmlFreeDoc(document);
    return result;
}
