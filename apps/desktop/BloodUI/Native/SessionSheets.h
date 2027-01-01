#pragma once
#import <AppKit/AppKit.h>

@class HGInputView;

// Each presentation is consumed once. Locking invalidates the whole session before callbacks run.
NSUUID *HGTrackPresentation(uint64_t session, dispatch_block_t cancel);
BOOL HGFinishPresentation(uint64_t session, NSUUID *token);
void HGInvalidatePresentations(uint64_t session);
void HGCheckSessionSheets(uint64_t session);

// Only opt in document-owned alerts, save/open panels and custom sheets.
// A lost owner receives NSModalResponseAbort for cleanup, never a delayed approval.
void HGPresentSessionSheet(HGInputView *view, id sheet, void (^completion)(NSModalResponse));
