#import "SessionSheets.h"
#import <QuartzCore/QuartzCore.h>
#import "InputView.h"
#import "LiveFrames.h"
#import "../Metal/HGCanvas.h"

static uint64_t offset(NSUInteger index) {
    return index == NSNotFound ? UINT64_MAX : index;
}

static NSString *plain(id value) {
    if ([value isKindOfClass:NSAttributedString.class]) return [value string];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

typedef NS_ENUM(NSUInteger, HGInputTarget) {
    HGWorkspaceTarget, HGOpeningTarget, HGLoginTarget
};

@implementation HGInputView {
    HGInputTarget _inputTarget;
    NSTimeInterval _inputSince;
    BOOL _ignoreMouseSequence;
    BOOL _inspectionPress;
    HGCanvas *_canvas;
    NSTimer *_timer;
    NSTimer *_completionTimer;
    NSTimer *_composingSearchTimer;
    uint64_t _completionVersion;
    uint64_t _completionTab;
    uint64_t _completionDue;
    BOOL _retryPending;
    NSPoint _startPoint;
    BOOL _tabDrag;
    BOOL _fieldCompositionKey;
    BOOL _koreanKey;
    NSUInteger _hangulEnd;
    __weak HGInputView *_explorerTarget;
}

- (instancetype)initWithFrame:(NSRect)frame handle:(uint64_t)handle {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _sessionHandle = handle;
    HGLiveLayer *surface = [HGLiveLayer layer];
    surface.frame = self.bounds;
    _canvas = [[HGCanvas alloc] initWithLayer:surface];
    if (!_canvas) return nil;
    self.layer = surface;
    self.wantsLayer = YES;
    NSTrackingAreaOptions options = NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect |
                                    NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil]];
    [self observeAppearance];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(inputSourceChanged:)
        name:NSTextInputContextKeyboardSelectionDidChangeNotification object:nil];
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityTextAreaRole;
    self.accessibilityLabel = @"개요 편집기";
    return self;
}

- (void)inputSourceChanged:(NSNotification *)note {
    [self clearHangulHint];
}

- (void)clearHangulHint {
    _koreanKey = NO;
    if (!_hangulEnd) return;
    _hangulEnd = 0;
    [self paint];
}

- (uint64_t)handle {
    return _sessionHandle && hg_use_window(_sessionHandle, _workspaceID) ? _sessionHandle : 0;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)canBecomeKeyView { return YES; }

- (BOOL)send:(HGEvent)e text:(NSString *)text {
    NSAssert(NSThread.isMainThread, @"Only the AppKit thread may dispatch editor events");
    if (self.inspecting && (e.op == HGActivateControl || e.op == HGControlKey || e.op == HGKeyStroke ||
        e.op == HGSelect || e.op == HGMark || e.op == HGInsert || e.op == HGFinish)) return NO;
    if (self.inspecting && (self.window.attachedSheet || !hg_query(self.handle, HGReady))) [self cancelInspection];
    BOOL fromIME = e.op == HGInsert || e.op == HGMark || e.op == HGFinish;
    BOOL viewOnly = e.op == HGDragTick || e.op == HGCompletionTick || e.op == HGBlink || e.op == HGScroll || e.op == HGResize || e.op == HGPoll || e.op == HGAutosave;
    // Modeless Korean input commits each edit, including replacements of the preceding syllable.
    // Keep its visual hint local to this view and never expose it as marked text to AppKit.
    BOOL modeless = _koreanKey && e.op == HGInsert && text.length == 1 &&
        hg_korean_glyph([text characterAtIndex:0]) && !self.hasMarkedText &&
        ((e.c == UINT64_MAX && !e.d) || (e.d == 1 && e.c < NSNotFound && e.c + 1 == self.selectedRange.location));
    if (modeless && _hangulEnd && NSEqualRanges(self.selectedRange, NSMakeRange(_hangulEnd, 0))) {
        e.a = _hangulEnd;
    }
    BOOL continuing = (modeless && e.a) || (e.op == HGMark && text.length && self.hasMarkedText);
    if (!viewOnly) _hangulEnd = 0;
    if (!viewOnly || e.op == HGScroll || e.op == HGResize) [self dismissControlHint];
    if (!viewOnly && e.op != HGKeyStroke && [self cancelPicture] && (e.op == HGCancel || e.op == HGUndo)) return YES;
    BOOL wasMarked = !viewOnly && !fromIME && self.hasMarkedText;
    if (fromIME && e.op != HGFinish && !text) return NO;
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (text && !bytes) return NO;
    const uint8_t *data = bytes.length ? bytes.bytes : (const uint8_t *)"";
    [self advanceMotion];
    HGInputView *previous = _explorerTarget;
    if (e.op == HGDrag || e.op == HGMouseUp || (previous && e.op == HGDragTick)) {
        _explorerTarget = explorerDestination(self, &e, _startPoint);
    }
    BOOL openingMenu = !viewOnly && !fromIME && !hg_pane_menu_state(self.handle);
    BOOL ok = hg_action(self.handle, e.op, e.a, e.b, e.c, e.d, e.x, e.y, data, bytes.length);
    if (blood_last_trap_code()) {
        NSLog(@"Blood input error: %s", blood_last_trap_msg());
        HGCheckSessionSheets(self.sessionHandle);
        return NO;
    }
    HGCheckSessionSheets(self.sessionHandle);
    if (!self.handle) { syncWorkspaceWindows(self, e.op); return NO; }
    [self updateWindowTitleAfter:e.op];
    if (ok && openingMenu && hg_pane_menu_state(self.handle)) {
        if (![self canEditExplorer:HGCopy]) hg_disable_menu_edit(self.handle, HGCopy);
        if (![self canEditExplorer:HGCut]) hg_disable_menu_edit(self.handle, HGCut);
        if (![self canEditExplorer:HGPaste]) hg_disable_menu_edit(self.handle, HGPaste);
    }
    if (ok && modeless) {
        NSRange caret = self.selectedRange;
        if (!caret.length && caret.location != NSNotFound) _hangulEnd = caret.location;
    }
    if (ok && (e.op == HGPalette || e.op == HGKeyStroke) && hg_query(self.handle, HGField) == HGPalette)
        [self refreshPaletteImage];
    if (previous || _explorerTarget) {
        if (!hg_explorer_drag(self.handle)) _explorerTarget = nil;
        if (previous != _explorerTarget && previous.window) [previous paint];
        if (_explorerTarget.window && (ok || previous != _explorerTarget)) [_explorerTarget paint];
        hg_use_window(self.sessionHandle, self.workspaceID);
    }
    if ((e.op == HGPoll || e.op == HGKeyStroke) && !ok) return NO;
    [self scheduleMotion];
    if (e.op == HGDragTick) {
        if (!ok) return NO;
        [self paint];
        [self refreshPointerCursor];
        return YES;
    }
    if (wasMarked && !self.hasMarkedText) [self.inputContext discardMarkedText];
    // A rejected edit can still unfold rows. Always refresh live IME geometry.
    if (e.op != HGBlink) [self.inputContext invalidateCharacterCoordinates];
    BOOL typed = fromIME || e.op == HGDeleteBackward || e.op == HGDeleteForward ||
                 e.op == HGDeleteTo || e.op == HGPaste || e.op == HGNewline;
    if (ok && fromIME) [self updateComposingSearchAfter:e.op];
    [self scheduleCompletionAfterTyping:ok && typed];
    [self paintMeasuring:e.op != HGBlink];
    [self scheduleBlinkKeepingDeadline:continuing || (viewOnly && e.op != HGBlink) afterInput:!viewOnly];
    [self updateMenus];
    if (hg_query(self.handle, HGEffect)) [self runEffect];
    syncWorkspaceWindows(self, e.op);
    if ((!viewOnly || (e.op == HGPoll && ok)) &&
        (self.accessibilityHelp.length || inlineNameInput(hg_query(self.handle, HGField)))) [self updateNameError];
    if (!viewOnly) {
        NSAccessibilityPostNotification(self, NSAccessibilitySelectedTextChangedNotification);
        if (wasMarked || (e.op != HGMove && e.op != HGVisualMove && e.op != HGSelect &&
                          e.op != HGSelectAll && e.op != HGDrag && e.op != HGFocus && e.op != HGCopy)) {
            NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
        }
    }
    // A cancelled worker sends no completion. Also show the browser cancel
    // button immediately when a login action has just started the worker.
    if (ok && (e.op == HGCancel || e.op == HGControlKey || e.op == HGActivateControl ||
               e.op == HGMouseUp || e.op == HGNewline) &&
        (hg_query(self.handle, HGLoginWaiting) || hg_query(self.handle, HGOpening))) [self poll];
    return ok;
}

- (void)updateComposingSearchAfter:(HGAction)op {
    [_composingSearchTimer invalidate];
    _composingSearchTimer = nil;
    if (op != HGMark || !hg_composing_search_waiting(self.handle)) return;
    __weak HGInputView *weak = self;
    _composingSearchTimer = [NSTimer scheduledTimerWithTimeInterval:0.120 repeats:NO block:^(NSTimer *timer) {
        HGInputView *view = weak;
        if (!view || view->_composingSearchTimer != timer) return;
        view->_composingSearchTimer = nil;
        if (!view.window) return;
        uint64_t handle = view.handle;
        if (!handle || !hg_composing_search_tick(handle)) return;
        [view.inputContext invalidateCharacterCoordinates];
        [view paint];
    }];
}

- (void)scheduleCompletionAfterTyping:(BOOL)typed {
    uint64_t version = hg_query(self.handle, HGCompletionRevision);
    uint64_t tab = version ? hg_query(self.handle, HGCurrentTab) : 0;
    uint64_t now = (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000);
    uint64_t due = hg_completion_due(self.handle, now, typed);
    if (version == _completionVersion && tab == _completionTab && due == _completionDue &&
        _completionTimer.valid) return;
    [_completionTimer invalidate];
    _completionTimer = nil;
    if (!due || !version || version == UINT64_MAX) return;
    _completionDue = due;
    _completionVersion = version;
    _completionTab = tab;
    __weak HGInputView *weak = self;
    double delay = due > now ? (due - now) / 1000.0 : 0.001;
    _completionTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        HGInputView *view = weak;
        if (!view || view->_completionTimer != timer || !view.window || !view.handle) return;
        view->_completionTimer = nil;
        uint64_t tick = (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000);
        BOOL animate = view.window.visible && !view.hiddenOrHasHiddenAncestor &&
                       !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        [view send:(HGEvent){.op = HGCompletionTick, .a = version, .b = tab, .c = tick, .d = animate} text:nil];
    }];
}

- (void)scheduleBlinkKeepingDeadline:(BOOL)keep afterInput:(BOOL)input {
    uint64_t delay = hg_query(self.handle, HGBlinkDelay);
    BOOL enabled = delay && delay != UINT64_MAX;
    if (enabled && keep && _timer.valid) return;
    [_timer invalidate];
    _timer = nil;
    if (!enabled) return;
    BOOL composing = self.hasMarkedText || _hangulEnd != 0;
    NSTimeInterval interval = composing ? delay / 1000.0 : (input ? 1.0 : 0.5);
    __weak HGInputView *weakView = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:NO block:^(__unused NSTimer *timer) {
        [weakView send:(HGEvent){.op = HGBlink} text:nil];
    }];
}

// A visible background window can replay its frame without taking the
// editor binding. These updates do not generate samples for the next tick.
- (void)paintLiveSample {
    if (!_measuresFrames || !_canvas || NSIsEmptyRect(self.bounds)) return;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        hg_render_live(self->_sessionHandle, self->_workspaceID,
                       (uintptr_t)(__bridge void *)self->_canvas, self->_hangulEnd);
    }];
}

- (BOOL)presentMeasuring:(BOOL)measure {
    if (!_canvas || !self.window.visible || NSIsEmptyRect(self.bounds)) return YES;
    uint64_t handle = self.handle;
    if (!handle) return NO;
    [self syncAppearance:handle];
    [self advanceMotion];
    self.layer.contentsScale = self.window.backingScaleFactor;
    __block BOOL ok;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        HGLiveLayer *meter = measure && self.measuresFrames ? (HGLiveLayer *)self.layer : nil;
        [meter beginFrame];
        ok = hg_render_with_hangul(self.handle, (uintptr_t)(__bridge void *)self->_canvas, self->_hangulEnd);
        [meter endFrame:ok];
    }];
    if (ok) {
        HGInputTarget target = hg_query(handle, HGReady) ? HGWorkspaceTarget :
            hg_query(handle, HGControlsActive) ? HGLoginTarget : HGOpeningTarget;
        if (_inputTarget != target) {
            _inputTarget = target;
            _inputSince = NSProcessInfo.processInfo.systemUptime;
            _ignoreMouseSequence = YES;
        }
    }
    if (ok && !_tabDrag && hg_popover_cursor_changed(handle)) [self refreshPopoverCursor];
    [self scheduleMotion];
    return ok;
}

#ifdef R6_NATIVE_CHECKS
- (BOOL)saveCheckFrame:(NSString *)path {
    extern BOOL saveCheckFrame(HGCanvas *, NSString *);
    return self.window.visible && [self presentMeasuring:NO] && saveCheckFrame(_canvas, path);
}
#endif

- (void)paint {
    [self paintMeasuring:YES];
}

- (void)updateLiveVisibility {
    BOOL visible = self.window.visible && !self.hiddenOrHasHiddenAncestor &&
        (self.window.occlusionState & NSWindowOcclusionStateVisible);
    if (_measuresFrames == visible) return;
    _measuresFrames = visible;
    [(HGLiveLayer *)self.layer resetSamples];
}

- (void)paintMeasuring:(BOOL)measure {
    if ([self presentMeasuring:measure] || _retryPending) return;
    _retryPending = YES;
    __weak HGInputView *weakView = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        HGInputView *view = weakView;
        if (!view) return;
        view->_retryPending = NO;
        if (![view presentMeasuring:measure]) NSLog(@"Metal frame unavailable");
    });
}

- (void)resize {
    [self cancelInspection];
    NSSize size = self.bounds.size;
    if (!_canvas || !self.window || size.width < 1 || size.height < 1) return;
    [self send:(HGEvent){.op = HGResize, .x = size.width, .y = size.height} text:nil];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (!self.window) {
        [self updateLiveVisibility];
        [self dismissControlHint];
        [self stopMotion];
    }
    [_timer invalidate];
    [self resize];
}

- (void)setFrameSize:(NSSize)size {
    NSSize old = self.bounds.size;
    [super setFrameSize:size];
    if (!NSEqualSizes(old, self.bounds.size)) [self resize];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self.inputContext invalidateCharacterCoordinates];
    [self paint];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self paint];
}

// A click on an inactive window's arrows is a single history command.
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    return p.y >= 0 && p.y < 40 && hg_navigation_hit(self.handle, p.x, p.y);
}

- (void)sendFocus:(BOOL)focused {
    if (!focused) [self cancelInspection];
    NSEvent *event = NSApp.currentEvent;
    NSPoint p = NSMakePoint(-1, -1);
    if (focused && event.window == self.window &&
        (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown)) {
        p = [self convertPoint:event.locationInWindow fromView:nil];
    }
    [self send:(HGEvent){.op = HGFocus, .a = focused, .x = p.x, .y = p.y} text:nil];
}

- (void)refreshFocus {
    BOOL focused = self.window.keyWindow && self.window.firstResponder == self;
    if (!focused && _tabDrag) {
        _tabDrag = NO;
        [self previewTabDrag:nil];
        [NSCursor.arrowCursor set];
    }
    [self sendFocus:focused];
}

- (BOOL)becomeFirstResponder {
    [self sendFocus:self.window.keyWindow];
    return YES;
}

- (BOOL)resignFirstResponder {
    [self cancelInspection];
    [self send:(HGEvent){.op = HGFocus} text:nil];
    return YES;
}

// AppKit can deliver presses queued while the main thread was restoring a document.
- (BOOL)predatesInputTarget:(NSEvent *)event {
    return event.timestamp > 0 && event.timestamp < _inputSince;
}

- (void)mouseDown:(NSEvent *)event {
    _inspectionPress = self.inspecting;
    if (_inspectionPress) {
        _ignoreMouseSequence = YES;
        if (![self predatesInputTarget:event]) [self inspectionPointer:event];
        return;
    }
    _ignoreMouseSequence = [self predatesInputTarget:event];
    if (_ignoreMouseSequence) return;
    [self dismissControlHint];
    [self.window makeFirstResponder:self];
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (hg_title_drag(self.handle, p.x, p.y)) {
        if (event.clickCount == 2) [self.window performZoom:nil];
        else [self.window performWindowDragWithEvent:event];
        return;
    }
    uint64_t pane = hg_tab_space(self.handle, p.x, p.y);
    if (pane) {
        [self send:(HGEvent){.op = HGFocusPane, .a = pane} text:nil];
        return;
    }
    hg_control_pointer(self.handle, p.x, p.y, true);
    if (_tabDrag) [self previewTabDrag:nil];
    _tabDrag = NO;
    _startPoint = p;
    HGEvent e = {.op = HGMouseDown, .a = event.clickCount, .b = ((event.modifierFlags & NSEventModifierFlagShift) ? HGPointerShift : 0) |
                      ((event.modifierFlags & NSEventModifierFlagOption) ? HGPointerOption : 0) |
                      ((event.modifierFlags & NSEventModifierFlagCommand) ? HGPointerCommand : 0),
                 .c = UINT64_MAX, .x = p.x, .y = p.y};
    if (event.clickCount == 2 && hg_query(self.handle, HGReady) &&
        !hg_navigation_hit(self.handle, p.x, p.y) && !hg_live_hit(self.handle, p.x, p.y)) {
        if (![self prepareWordQuery]) return;
        uint64_t index = hg_hit(self.handle, p.x, p.y);
        NSString *text = [self textForKey:HGTextBody];
        if (index < text.length) {
            NSAttributedString *source = [[NSAttributedString alloc] initWithString:text];
            NSRange word = [source doubleClickAtIndex:index];
            e.c = offset(word.location);
            e.d = word.length;
        }
    }
    [self send:e text:nil];
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.inspecting) return;
    if (_ignoreMouseSequence) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (hg_query(self.handle, HGReady) && hg_query(self.handle, HGDraggedTab) &&
        (_tabDrag || hypot(p.x - _startPoint.x, p.y - _startPoint.y) >= 4.0)) {
        _tabDrag = YES;
        [self previewTabDrag:event];
        [self showPointer:NSCursor.closedHandCursor];
        return;
    }
    HGPointerModifiers modifiers = ((event.modifierFlags & NSEventModifierFlagOption) ? HGPointerOption : 0) |
                           ((event.modifierFlags & NSEventModifierFlagControl) ? HGPointerControl : 0);
    [self send:(HGEvent){.op = HGDrag, .b = modifiers, .x = p.x, .y = p.y} text:nil];
    [self cursorUpdate:event];
}

- (void)mouseUp:(NSEvent *)event {
    // Escape or a focus change can end inspection before the release arrives.
    if (_inspectionPress || self.inspecting) {
        if (_inspectionPress && self.inspecting) [self inspectionPointer:event];
        _inspectionPress = NO;
        return;
    }
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    hg_control_pointer(self.handle, p.x, p.y, false);
    if (_ignoreMouseSequence) {
        if (_tabDrag) {
            _tabDrag = NO;
            [self previewTabDrag:nil];
            [NSCursor.arrowCursor set];
        }
        return;
    }
    if (_tabDrag) {
        _tabDrag = NO;
        [NSCursor.arrowCursor set];
        if ([self finishTabDrag:event]) return;
    }
    HGPointerModifiers modifiers = ((event.modifierFlags & NSEventModifierFlagOption) ? HGPointerOption : 0) |
                           ((event.modifierFlags & NSEventModifierFlagControl) ? HGPointerControl : 0);
    [self send:(HGEvent){.op = HGMouseUp, .a = event.clickCount, .b = modifiers, .x = p.x, .y = p.y} text:nil];
    [self cursorUpdate:event];
}

- (void)keyDown:(NSEvent *)event {
    if (self.inspecting) { [self inspectionKey:event]; return; }
    if ([self predatesInputTarget:event]) return;
    if (!hg_query(self.handle, HGReady)) {
        // Never start an input-method session on behalf of a future document.
        if (event.isARepeat) return;
        if (event.keyCode == 53) [self send:(HGEvent){.op = HGCancel} text:nil];
        else if (hg_query(self.handle, HGControlsActive)) [self navigateControls:event];
        return;
    }
    BOOL enter = event.keyCode == 36 || event.keyCode == 76;
    if (enter || event.keyCode == 48 || event.keyCode == 53 || event.keyCode == 125 || event.keyCode == 126) {
        HGAction field = hg_query(self.handle, HGField);
        // Holding the key that committed an IME composition must not confirm the action.
        if (fieldIgnoresRepeatedEnter(field, enter, event.isARepeat)) return;
        if (event.keyCode == 53 && event.isARepeat && inlineNameInput(field)) return;
        BOOL documentFind = field == HGFind || field == HGReplaceInDocument;
        if (self.hasMarkedText && (documentFind || panelConsumesCompositionKey(field) || hg_query(self.handle, HGMentionActive))) {
            // The IME can commit and forward a selector in the same key event.
            _fieldCompositionKey = YES;
            [self interpretKeyEvents:@[event]];
            _fieldCompositionKey = NO;
            return;
        }
        if (enter && (documentFind || field == HGSearch)) {
            if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) return;
            BOOL shift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
            [self send:(HGEvent){.op = HGNewline, .a = shift ? HGShiftReturn : HGPlainReturn} text:nil];
            return;
        }
    }
    if (_tabDrag && event.keyCode == 53) {
        _tabDrag = NO;
        [self previewTabDrag:nil];
        [NSCursor.arrowCursor set];
        [self send:(HGEvent){.op = HGCancel} text:nil];
        return;
    }
    if (event.keyCode == 53 && hg_query(self.handle, HGDragStatus) > 0) {
        [self send:(HGEvent){.op = HGCancel} text:nil];
        [self refreshPointerCursor];
        return;
    }
    // Deletion and Option-Return must reach the current input source first.
    _koreanKey = !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) &&
        [self.inputContext.selectedKeyboardInputSource hasPrefix:@"com.apple.inputmethod.Korean."] &&
        !self.hasMarkedText;
    [self interpretKeyEvents:@[event]];
    _koreanKey = NO;
}

- (void)doCommandBySelector:(SEL)selector {
    if (_fieldCompositionKey && !self.hasMarkedText) return;
    if (![self handleCommand:selector]) [super doCommandBySelector:selector];
}

- (BOOL)hasMarkedText { return hg_query(self.handle, HGMarkedStart) != UINT64_MAX; }

- (NSRange)markedRange {
    uint64_t start = hg_query(self.handle, HGMarkedStart);
    if (start == UINT64_MAX) return NSMakeRange(NSNotFound, 0);
    return NSMakeRange(start, hg_query(self.handle, HGMarkedLength));
}

- (NSRange)selectedRange {
    return NSMakeRange(hg_query(self.handle, HGSelectionStart), hg_query(self.handle, HGSelectionLength));
}

- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText { return @[]; }

- (void)setMarkedText:(id)value selectedRange:(NSRange)selection replacementRange:(NSRange)range {
    _koreanKey = NO;
    HGEvent e = {.op = HGMark, .a = offset(selection.location), .b = selection.length,
                 .c = offset(range.location), .d = range.length};
    if (![self send:e text:plain(value)]) NSBeep();
}

- (void)unmarkText {
    [self clearHangulHint];
    if (self.hasMarkedText && ![self send:(HGEvent){.op = HGFinish} text:nil]) NSBeep();
}

- (void)insertText:(id)value {
    [self insertText:value replacementRange:NSMakeRange(NSNotFound, 0)];
}

- (void)insertText:(id)value replacementRange:(NSRange)range {
    HGEvent e = {.op = HGInsert, .c = offset(range.location), .d = range.length};
    if (![self send:e text:plain(value)]) NSBeep();
}

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actual {
    if (actual) *actual = NSMakeRange(NSNotFound, 0);
    NSString *source = [self textForKey:HGTextBody];
    if (!source || range.location > source.length) return nil;
    range.length = MIN(range.length, source.length - range.location);
    if (range.length) range = [source rangeOfComposedCharacterSequencesForRange:range];
    if (actual) *actual = range;
    return [[NSAttributedString alloc] initWithString:[source substringWithRange:range]];
}

- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actual {
    double rect[6];
    if (!self.window || !hg_rect(self.handle, offset(range.location), range.length, rect, 6)) {
        if (actual) *actual = NSMakeRange(NSNotFound, 0);
        return NSZeroRect;
    }
    if (actual) *actual = NSMakeRange(rect[4], rect[5]);
    NSRect local = NSMakeRect(rect[0], rect[1], rect[2], rect[3]);
    return [self.window convertRectToScreen:[self convertRect:local toView:nil]];
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point {
    if (!self.window) return NSNotFound;
    NSPoint local = [self convertPoint:[self.window convertPointFromScreen:point] fromView:nil];
    uint64_t index = hg_hit(self.handle, local.x, local.y);
    return index == UINT64_MAX ? NSNotFound : index;
}

- (id)accessibilityValue { return [self textForKey:HGTextBody]; }
- (NSString *)accessibilitySelectedText { return [self textForKey:HGTextSelection]; }
- (NSRange)accessibilitySelectedTextRange { return self.selectedRange; }
- (NSInteger)accessibilityNumberOfCharacters { return hg_query(self.handle, HGLength); }

- (void)setAccessibilitySelectedTextRange:(NSRange)range {
    [self send:(HGEvent){.op = HGSelect, .a = offset(range.location), .b = range.length} text:nil];
}

- (NSString *)accessibilityStringForRange:(NSRange)range {
    return [self attributedSubstringForProposedRange:range actualRange:NULL].string;
}

- (NSRect)accessibilityFrameForRange:(NSRange)range {
    return [self firstRectForCharacterRange:range actualRange:NULL];
}
@end
