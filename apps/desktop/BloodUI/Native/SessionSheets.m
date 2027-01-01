#import "SessionSheets.h"
#import "InputView.h"

static NSMutableDictionary<NSNumber *, NSMutableDictionary<NSUUID *, dispatch_block_t> *> *presentations;

NSUUID *HGTrackPresentation(uint64_t session, dispatch_block_t cancel) {
    NSCAssert(NSThread.isMainThread && session && cancel, @"Expected a live presentation owner");
    if (!presentations) presentations = [NSMutableDictionary new];
    if (!presentations[@(session)]) presentations[@(session)] = [NSMutableDictionary new];
    NSUUID *token = NSUUID.UUID;
    presentations[@(session)][token] = [cancel copy];
    return token;
}

BOOL HGFinishPresentation(uint64_t session, NSUUID *token) {
    NSMutableDictionary *active = presentations[@(session)];
    if (!token || !active[token]) return NO;
    [active removeObjectForKey:token];
    if (!active.count) [presentations removeObjectForKey:@(session)];
    return YES;
}

void HGInvalidatePresentations(uint64_t session) {
    NSDictionary *active = presentations[@(session)];
    [presentations removeObjectForKey:@(session)];
    for (dispatch_block_t cancel in active.allValues) cancel();
}

void HGCheckSessionSheets(uint64_t session) {
    if (presentations[@(session)] && hg_query(session, HGReady) != 1) HGInvalidatePresentations(session);
}

void HGPresentSessionSheet(HGInputView *view, id sheet, void (^completion)(NSModalResponse)) {
    NSWindow *parent = view.window;
    uint64_t session = view.sessionHandle;
    if (!parent || !session || hg_query(session, HGReady) != 1) {
        if (completion) completion(NSModalResponseAbort);
        return;
    }
    NSAlert *alert = [sheet isKindOfClass:NSAlert.class] ? sheet : nil;
    NSSavePanel *panel = [sheet isKindOfClass:NSSavePanel.class] ? sheet : nil;
    NSWindow *window = alert ? alert.window : sheet;
    NSUUID *token = HGTrackPresentation(session, ^{
        if (completion) completion(NSModalResponseAbort);
        if (panel) [panel cancel:nil];
        else if (window.sheetParent == parent) [parent endSheet:window returnCode:NSModalResponseCancel];
        [window orderOut:nil];
    });
    void (^finish)(NSModalResponse) = ^(NSModalResponse result) {
        if (!HGFinishPresentation(session, token) || !completion) return;
        BOOL current = view.window == parent && view.sessionHandle == session && hg_query(session, HGReady) == 1;
        completion(current ? result : NSModalResponseAbort);
    };
    if (alert) [alert beginSheetModalForWindow:parent completionHandler:finish];
    else if (panel) [panel beginSheetModalForWindow:parent completionHandler:finish];
    else [parent beginSheet:window completionHandler:finish];
}
