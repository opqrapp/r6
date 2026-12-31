#pragma once
#import <Foundation/Foundation.h>

@class HGInputView;

BOOL HGSaveLocalLinks(NSDictionary<NSString *, NSURL *> *links);
void HGOpenLocalLink(HGInputView *view, NSString *href);
// A failed conversion has no preview. Only an explicit choice may insert its source.
void HGPreviewLocalPaste(HGInputView *view, NSAttributedString *rendered, void (^confirm)(BOOL useLinks));
