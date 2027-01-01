#pragma once
#import <AppKit/AppKit.h>

@interface HGExternalPaste : NSObject
@property(nonatomic, copy) NSString *clip;
@property(nonatomic, copy) NSString *plain;
@property(nonatomic, copy) NSString *rendered;
@property(nonatomic, copy) NSAttributedString *preview;
@property(nonatomic, copy) NSDictionary<NSString *, NSURL *> *localLinks;
@property(nonatomic) BOOL needsConfirmation;
@property(nonatomic) BOOL blockedLocalPaste;
@end

extern NSPasteboardType const HGOutlineType;
NSPasteboardItem *HGCopiedTextItem(NSString *text, NSString *rich, NSString *markdown);
NSString *HGOutlinePlainText(NSArray<NSPasteboardItem *> *items);
BOOL HGHasFormattedText(NSArray<NSPasteboardType> *types);
HGExternalPaste *HGReadExternalPaste(NSPasteboardItem *item);
NSString *HGExternalClip(NSPasteboardItem *item, NSString **plain);
// A nil result leaves the ordinary plain-text insertion unchanged.
HGExternalPaste *HGGuardPlainPaste(NSArray<NSPasteboardItem *> *items, NSString *text);
