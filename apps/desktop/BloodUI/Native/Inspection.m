#import "InputView.h"

// Wire values in Inspection/inspect_overlay.blood. The editor owns the pinned
// glossary path and all drawing, including the controls and their hit regions.
typedef NS_ENUM(uint64_t, HGInspectionInput) {
    InspectBegin = 1, InspectPin, InspectMove, InspectDown, InspectUp, InspectCancel,
    InspectParent, InspectChild, InspectCopy, InspectAgain, InspectCopied, InspectFailed
};

typedef NS_ENUM(uint64_t, HGInspectionResult) {
    InspectOff, InspectTracking, InspectPinned, InspectWriteClipboard
};

@implementation HGInputView (Inspection)

- (BOOL)canInspect {
    return self.window && self.window.firstResponder == self && !self.window.attachedSheet &&
        !self.hasMarkedText && !self.preparingPicture && !self.dragTimer.valid &&
        hg_query(self.handle, HGReady) == 1 && !hg_query(self.handle, HGGalleryActive) &&
        !hg_query(self.handle, HGDragStatus) && !hg_query(self.handle, HGRecordingShortcut);
}

- (void)inspect:(HGInspectionInput)action at:(NSPoint)p {
    HGInspectionResult result = hg_inspection(self.handle, action, p.x, p.y);
    if (result == InspectWriteClipboard) {
        NSString *path = [self textForKey:HGTextInspection];
        BOOL copied = path.length && [self copyText:path rich:nil];
        result = hg_inspection(self.handle, copied ? InspectCopied : InspectFailed, 0, 0);
    }
    self.inspecting = result != InspectOff;
    self.inspectionPinned = result == InspectPinned;
    [self paint];
    [self refreshPointerCursor];
}

- (void)beginInspection:(BOOL)pin {
    if (!self.canInspect || NSEvent.pressedMouseButtons) { NSBeep(); return; }
    [self dismissControlHint];
    NSPoint point = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    [self inspect:pin ? InspectPin : InspectBegin at:point];
}

- (void)cancelInspection {
    if (!self.inspecting) return;
    hg_inspection(self.handle, InspectCancel, 0, 0);
    self.inspecting = NO;
    self.inspectionPinned = NO;
    [self refreshPointerCursor];
}

- (void)inspectionPointer:(NSEvent *)event {
    if (!self.canInspect) {
        [self cancelInspection];
        [self paint];
        return;
    }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    switch (event.type) {
        case NSEventTypeLeftMouseDown: [self inspect:InspectDown at:point]; break;
        case NSEventTypeLeftMouseUp: [self inspect:InspectUp at:point]; break;
        default:
            if (!self.inspectionPinned) [self inspect:InspectMove at:point];
            break;
    }
}

- (void)inspectionKey:(NSEvent *)event {
    if (event.isARepeat || self.hasMarkedText || [self predatesInputTarget:event]) return;
    NSEventModifierFlags modifiers = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    if (modifiers == NSEventModifierFlagCommand && event.keyCode == 8) {
        [self inspect:InspectCopy at:NSZeroPoint];
        return;
    }
    if (modifiers) return;
    switch (event.keyCode) {
        case 53: [self inspect:InspectCancel at:NSZeroPoint]; break;
        case 123: case 126: [self inspect:InspectParent at:NSZeroPoint]; break;
        case 124: case 125: [self inspect:InspectChild at:NSZeroPoint]; break;
        case 36: case 76:
            if (self.inspectionPinned) [self inspect:InspectAgain at:NSMakePoint(-1, -1)];
            else [self beginInspection:YES];
            break;
    }
}
@end
