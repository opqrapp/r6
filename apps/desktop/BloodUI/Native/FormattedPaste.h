#pragma once
#import <AppKit/AppKit.h>
#import "CommandArguments.h"

NS_ASSUME_NONNULL_BEGIN

@interface HGFormattedPaste : NSObject
@property(nonatomic, readonly) NSDictionary<NSString *, NSURL *> *localLinks;
@property(nonatomic) BOOL needsConfirmation;
@property(nonatomic) BOOL blockedLocalPaste;
- (void)append:(NSAttributedString *)text style:(HGParagraphStyle)style
         depth:(NSUInteger)depth language:(nullable NSString *)language;
// Depth is relative to the current section. A heading inside a list
// belongs to its item and does not start a document section.
- (void)append:(NSAttributedString *)text style:(HGParagraphStyle)style
         depth:(NSUInteger)depth language:(nullable NSString *)language inList:(BOOL)inList;
- (nullable NSString *)clip;
- (NSString *)plainText;
- (NSAttributedString *)preview;
- (BOOL)hasFormatting;
- (void)appendRich:(NSAttributedString *)text style:(HGParagraphStyle)style depth:(NSUInteger)depth inList:(BOOL)inList;
- (void)noteHTMLIndent:(NSString *)indent;
- (void)finishRich;
- (NSString *)selectionText;
- (BOOL)endsWithEmptyBody;
@end

HGFormattedPaste * _Nullable HGMarkdownPaste(NSString *text, BOOL explicitMarkdown);
HGFormattedPaste * _Nullable HGRTFPaste(NSData *data);
HGFormattedPaste * _Nullable HGHTMLPaste(NSData *data);

NS_ASSUME_NONNULL_END
