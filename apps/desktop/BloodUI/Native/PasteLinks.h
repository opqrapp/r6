#pragma once
#import <Foundation/Foundation.h>

NSURL *HGPasteFileURL(NSString *target);
BOOL HGPasteWebLink(NSString *target);
NSString *HGPreparePasteLinks(NSString *source, BOOL explicitMarkdown, BOOL *confirm, NSMutableArray<NSString *> *literals);
NSAttributedString *HGRestorePasteLinks(NSAttributedString *parsed, NSArray<NSString *> *literals);

typedef NS_ENUM(NSUInteger, HGPasteSyntax) {
    HGPastePlainText, HGPasteMarkdown, HGPasteRichText
};
NSAttributedString *HGInlinePasteLinks(NSAttributedString *text, HGPasteSyntax syntax, BOOL *confirm);

BOOL HGHasLocalPasteCandidate(NSString *source, BOOL explicitMarkdown);
BOOL HGVisibleLocalToken(NSAttributedString *text, BOOL explicitMarkdown);
