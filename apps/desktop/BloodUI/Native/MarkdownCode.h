#pragma once
#import <Foundation/Foundation.h>

@interface HGMarkdownCode : NSObject
@property(nonatomic) NSUInteger end;
@property(nonatomic) BOOL verbatim;
@property(nonatomic) NSUInteger indent;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *language;
@end

NSRegularExpression *HGMarkdownPrefix(void);
NSDictionary<NSNumber *, HGMarkdownCode *> *HGMarkdownCodeBlocks(NSArray<NSString *> *lines,
    NSRegularExpression *prefix, BOOL explicitMarkdown);
