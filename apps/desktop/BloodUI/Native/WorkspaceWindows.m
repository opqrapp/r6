#import "TabPreview.h"
#import "StoreCodes.h"

extern void dp_feedback_close(uint64_t window);

// A detached tab has another AppKit window, but the same Blood editor handle.
// Dispatch stays on the main thread and never nests calls to a mutable editor.
@interface HGWorkspaceWindow : NSObject <NSWindowDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) HGInputView *view;
@property (nonatomic) BOOL removing;
@end

static __weak HGInputView *primary;
static NSMutableDictionary<NSNumber *, HGWorkspaceWindow *> *detached;
static BOOL refreshing;

@implementation HGWorkspaceWindow
- (void)windowDidBecomeKey:(NSNotification *)note { [_view refreshFocus]; }
- (void)windowDidResignKey:(NSNotification *)note { [_view refreshFocus]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)note {
    [_view updateLiveVisibility];
    [_view paint];
}
- (void)windowDidMove:(NSNotification *)note { [_view.inputContext invalidateCharacterCoordinates]; }
- (BOOL)windowShouldClose:(NSWindow *)window {
    if (_removing) return YES;
    if (![_view flushEdits]) return NO;
    if (!hg_close_window(_view.handle, _view.workspaceID)) return NO;
    _removing = YES;
    return YES;
}
- (void)windowWillClose:(NSNotification *)note {
    dp_feedback_close(_view.workspaceID);
    dp_service(HGStoreCloseFeedback, _view.workspaceID, 0, NULL, 0);
    [_view disconnectKeys];
    _window.delegate = nil;
    _window.contentView = nil;
    [detached removeObjectForKey:@(_view.workspaceID)];
    if (detached.count == 0 && !primary.window.visible && !primary.window.miniaturized)
        [primary.window makeKeyAndOrderFront:nil];
}
@end

@implementation HGInputView (FindResults)
- (void)startupReady:(NSNotification *)notification {
    // Startup belongs to the shared backend. Use the timer's current window,
    // even if the user switched windows while logging in again.
    if (self != primary || refreshing || !self.sessionHandle || NSApp.modalWindow) return;
    HGInputView *target = pollTarget(self);
    if (!target.window || target.sessionHandle != self.sessionHandle || detached[@(target.workspaceID)].removing) return;
    if (target.window.attachedSheet || target.hasMarkedText) return;
    [target poll];
}

- (void)findResultsReady:(NSNotification *)notification {
    if (self != primary) return;
    NSNumber *window = notification.userInfo[@"window"];
    uint64_t ticket = [notification.userInfo[@"ticket"] unsignedLongLongValue];
    HGInputView *target = window.unsignedLongLongValue ? detached[window].view : primary;
    if (target && ticket) [target send:(HGEvent){.op = HGPoll, .d = ticket} text:nil];
}

- (void)workspaceRequestReady:(NSNotification *)notification {
    if (self != primary || refreshing || !self.sessionHandle) return;
    NSNumber *window = notification.userInfo[@"window"];
    NSNumber *document = notification.userInfo[@"document"];
    if (!window || !document || hg_query(self.sessionHandle, HGPanelOwner) != window.unsignedLongLongValue) return;
    HGWorkspaceWindow *child = detached[window];
    HGInputView *target = window.unsignedLongLongValue ? child.view : self;
    if (child.removing || !target.window || target.sessionHandle != self.sessionHandle) return;
    // Bind the owner before checking its selection. The timer remains the fallback.
    if (!target.handle || hg_query(self.sessionHandle, HGDocument) != document.unsignedLongLongValue) return;
    [target poll];
}
@end

void registerWorkspace(HGInputView *view) {
    [NSNotificationCenter.defaultCenter addObserver:view selector:@selector(startupReady:)
                                              name:@"R6DesktopStartupReady" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:view selector:@selector(workspaceRequestReady:)
                                              name:@"R6DesktopWorkspaceReady" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:view selector:@selector(findResultsReady:)
                                              name:@"R6DesktopFindReady" object:nil];
    primary = view;
    detached = [NSMutableDictionary new];
}

HGInputView *pollTarget(HGInputView *source) {
    if (source != primary || !detached.count) return source;
    uint64_t owner = hg_query(source.sessionHandle, HGPanelOwner);
    if (owner != UINT64_MAX) return detached[@(owner)].view ?: primary;
    for (HGWorkspaceWindow *child in detached.allValues) {
        if (child.window.keyWindow || child.window.attachedSheet) return child.view;
    }
    return primary;
}

// The key window saves its own edits under its own binding, also while the
// timer polls the window of a pending organization switch.
HGInputView *autosaveTarget(HGInputView *source) {
    HGInputView *polled = pollTarget(source);
    if (!primary || !detached.count || polled.sessionHandle != primary.sessionHandle) return polled;
    if (primary.window.keyWindow) return primary;
    for (HGWorkspaceWindow *child in detached.allValues) {
        if (child.window.keyWindow) return child.view;
    }
    return polled;
}

BOOL flushWorkspaceWindows(void) {
    for (HGWorkspaceWindow *child in detached.allValues) {
        if (![child.view flushEdits]) return NO;
    }
    return YES;
}

void closeWorkspaceWindows(void) {
    for (HGWorkspaceWindow *child in detached.allValues) {
        child.removing = YES;
        [child.window close];
    }
}

static HGInputView *showTarget(HGInputView *source, uint64_t target) {
    if (target == 0) return primary;
    HGWorkspaceWindow *child = detached[@(target)];
    if (child) return child.view;
    uint64_t session = source.sessionHandle;
    if (!hg_use_window(session, target)) return nil;
    NSRect bounds = source.bounds;
    HGInputView *view = [[HGInputView alloc] initWithFrame:bounds handle:session];
    if (!view) {
        // The tab is still live. Return it to the primary window before closing.
        if (hg_action(session,HGDetachTab,0,0,0,0,0,0,(const uint8_t *)"",0))
            hg_close_window(session,target);
        NSBeep();
        return nil;
    }
    view.workspaceID = target;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:bounds styleMask:primary.window.styleMask & ~NSWindowStyleMaskFullScreen
                                                     backing:NSBackingStoreBuffered defer:NO];
    child = [HGWorkspaceWindow new];
    child.window = window;
    child.view = view;
    detached[@(target)] = child;
    window.delegate = child;
    window.releasedWhenClosed = NO;
    window.contentMinSize = primary.window.contentMinSize;
    installWorkspaceChrome(window, view);
    NSRect frame = source.window.frame;
    NSPoint point = source.tabDropPoint ? source.tabDropPoint.pointValue
                                       : NSMakePoint(NSMidX(frame), NSMaxY(frame) - 72);
    positionTabWindow(view, point, source);
    [view connectKeys];
    return view;
}

static void refreshView(HGInputView *view, HGAction op) {
    [view updateWindowTitleAfter:op];
    if (view.window.visible) [view paint];
}

void syncWorkspaceWindows(HGInputView *source, HGAction op) {
    if (refreshing || !primary || source.sessionHandle != primary.sessionHandle) return;
    uint64_t handle = source.sessionHandle;
    // The restore receipt has already been painted. Refresh its owner on the
    // next main queue turn, with the regular timer as a fallback.
    if (hg_query(handle, HGRestoreRefresh) && hg_query(handle, HGPanelOwner) == source.workspaceID) {
        __weak HGInputView *owner = source;
        dispatch_async(dispatch_get_main_queue(), ^{
            HGInputView *view = owner;
            if (view.window && view.sessionHandle == handle && hg_query(handle, HGRestoreRefresh) &&
                hg_query(handle, HGPanelOwner) == view.workspaceID) [view poll];
        });
    }
    uint64_t target = hg_query(handle, HGWindowTarget);
    if (target == UINT64_MAX && !detached.count) return;
    if (source.handle) {
        if (source.hasMarkedText) return;
        if (target == UINT64_MAX && !hg_refresh_peers(handle, op)) return;
    }
    if (op == HGBlink || op == HGResize || op == HGScroll || op == HGDrag) return;
    refreshing = YES;
    if (target != UINT64_MAX) {
        hg_action(handle, HGCancelDrag, 0, 0, 0, 0, 0, 0, (const uint8_t *)"", 0);
        HGInputView *view = showTarget(source, target);
        [view.window makeKeyAndOrderFront:nil];
        [view.window makeFirstResponder:view];
        [view refreshFocus];
    }
    for (HGWorkspaceWindow *child in detached.allValues) {
        if (!hg_use_window(handle, child.view.workspaceID)) {
            child.removing = YES;
            [child.window close];
            [primary.window makeKeyAndOrderFront:nil];
        } else if (!hg_query(handle,HGTabCount) && !hg_query(handle,HGField) && !hg_query(handle,HGKeepsEmptyWindow)) {
            // A window that chose its organization stays open, even for an empty one.
            [child.window performClose:nil];
        } else if (child.view != source) {
            refreshView(child.view, op);
        }
    }
    if (source != primary) refreshView(primary, op);
    hg_use_window(handle, source.workspaceID);
    refreshing = NO;
}

@implementation HGInputView (TabMovement)
- (HGInputView *)tabDestination:(NSEvent *)event point:(NSPoint *)point {
    NSPoint screen = [self.window convertPointToScreen:event.locationInWindow];
    if (NSPointInRect(screen, self.window.frame)) {
        *point = [self convertPoint:event.locationInWindow fromView:nil];
        return self;
    }
    for (NSWindow *window in NSApp.orderedWindows) {
        if (!window.visible || window.miniaturized || window.ignoresMouseEvents ||
            !window.onActiveSpace || !NSPointInRect(screen,window.frame)) continue;
        if (![window.initialFirstResponder isKindOfClass:HGInputView.class] || window.attachedSheet) break;
        HGInputView *view = (HGInputView *)window.initialFirstResponder;
        if (view.sessionHandle != self.sessionHandle) break;
        *point = [view convertPoint:[window convertPointFromScreen:screen] fromView:nil];
        BOOL strip = hg_tab_strip(view.handle, point->x, point->y);
        hg_use_window(self.sessionHandle, self.workspaceID);
        return strip ? view : nil;
    }
    return nil;
}

- (void)previewTabDrag:(NSEvent *)event {
    static __weak HGInputView *previous;
    static HGTabPreview *preview;
    uint64_t tab = event ? hg_query(self.handle, HGDraggedTab) : 0;
    NSPoint p = NSZeroPoint;
    HGInputView *view = tab ? [self tabDestination:event point:&p] : nil;
    if (previous && previous != view && previous != self && hg_tab_hover(previous.handle, 0, 0, 0)) [previous paint];
    if (!tab || view) [preview hide];
    if (!tab) preview = nil;
    if (view != self && (!tab || previous == self || !preview)) {
        if (hg_tab_hover(self.handle, tab, -1, -1)) [self paint];
    }
    if (view && hg_tab_hover(view.handle, tab, p.x, p.y)) [view paint];
    previous = view;
    hg_use_window(self.sessionHandle, self.workspaceID);
    if (tab && !view) {
        BOOL moves = self.workspaceID && hg_query(self.handle,HGTabCount) == 1;
        if (moves && (self.window.styleMask & NSWindowStyleMaskFullScreen)) return;
        if (!preview) preview = [HGTabPreview new];
        [preview showTab:tab from:self at:[self.window convertPointToScreen:event.locationInWindow]];
    }
}

- (BOOL)finishTabDrag:(NSEvent *)event {
    [self previewTabDrag:nil];
    uint64_t tab = hg_query(self.handle, HGDraggedTab);
    if (!tab) return YES;
    NSPoint p;
    HGInputView *view = [self tabDestination:event point:&p];
    if (!view) {
        hg_action(self.handle, HGCancelDrag, 0, 0, 0, 0, 0, 0, NULL, 0);
        if (self.workspaceID && hg_query(self.handle, HGTabCount) == 1) {
            positionTabWindow(self, [self.window convertPointToScreen:event.locationInWindow], nil);
        } else {
            self.tabDropPoint = [NSValue valueWithPoint:[self.window convertPointToScreen:event.locationInWindow]];
            [self send:(HGEvent){.op=HGDetachTab,.a=tab} text:nil];
            self.tabDropPoint = nil;
        }
        return YES;
    }
    BOOL moved = hg_drop_tab(self.handle, tab, view.workspaceID, p.x, p.y);
    [self paint];
    if (moved) {
        if (self.handle) [self updateWindowTitleAfter:HGDetachTab];
        syncWorkspaceWindows(self, HGDetachTab);
    }
    // An invalid drop is still a completed gesture, never a second mouse-up.
    return YES;
}
@end
