#pragma once
#import "FormattedPaste.h"
#import "MarkdownCode.h"
#import "PasteLinks.h"

@interface HGPasteParagraph : NSObject
@property(nonatomic) NSUInteger end;
@property(nonatomic, copy) NSArray<NSAttributedString *> *rows;
@end

void HGEachPasteParagraph(NSArray<NSString *> *lines, NSDictionary<NSNumber *, HGMarkdownCode *> *blocks,
                          void (^visit)(NSRange range, NSString *source));
NSDictionary<NSNumber *, HGPasteParagraph *> *HGResolvePasteParagraphs(NSArray<NSString *> *lines,
    NSDictionary<NSNumber *, HGMarkdownCode *> *blocks, HGPasteSyntax syntax,
    NSDictionary<NSNumber *, NSAttributedString *> *rich, HGFormattedPaste *paste);
NSArray<NSString *> *HGJoinPasteDestinations(NSArray<NSString *> *lines,
    NSDictionary<NSNumber *, HGMarkdownCode *> *blocks, BOOL explicitMarkdown);
