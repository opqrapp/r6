#import "InputView.h"
#import "../Metal/HGCanvas.h"

// Wire values in Inspection/inspect_overlay.blood. The editor owns the pinned
// glossary path and all drawing, including the controls and their hit regions.
typedef NS_ENUM(uint64_t, HGInspectionInput) {
    InspectBegin = 1, InspectPin, InspectMove, InspectDown, InspectUp, InspectCancel,
    InspectParent, InspectChild, InspectCopy, InspectAgain, InspectCopied, InspectFailed
};

typedef NS_ENUM(uint64_t, HGInspectionResult) {
    InspectOff, InspectTracking, InspectPinned, InspectWriteClipboard, InspectWriteImage
};

@implementation HGInputView (Inspection)

- (BOOL)canInspect {
    return self.window && self.window.firstResponder == self && !self.window.attachedSheet &&
        !self.hasMarkedText && !self.preparingPicture && !self.dragTimer.valid &&
        hg_query(self.handle, HGReady) == 1 && !hg_query(self.handle, HGGalleryActive) &&
        !hg_query(self.handle, HGDragStatus) && !hg_query(self.handle, HGRecordingShortcut);
}

- (BOOL)copyInspectionImage {
    double rect[4];
    if (!hg_inspection_bounds(self.handle, rect, 4)) return NO;
    HGCanvas *canvas = [[HGCanvas alloc] initWithCaptureRect:NSMakeRect(rect[0], rect[1], rect[2], rect[3])];
    if (!canvas) return NO;
    __block BOOL rendered;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        rendered = hg_inspection_render(self.handle, (uintptr_t)(__bridge void *)canvas);
    }];
    NSData *png = rendered ? canvas.capturePNG : nil;
    NSPasteboardItem *item = [NSPasteboardItem new];
    if (!png.length || ![item setData:png forType:NSPasteboardTypePNG]) return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    return [board writeObjects:@[item]];
}

- (void)inspect:(HGInspectionInput)action at:(NSPoint)p {
    HGInspectionResult result = hg_inspection(self.handle, action, p.x, p.y);
    if (result == InspectWriteImage) {
        BOOL copied = [self copyInspectionImage];
        result = hg_inspection(self.handle, copied ? InspectCopied : InspectFailed, 0, 0);
    } else if (result == InspectWriteClipboard) {
        NSString *path = [self textForKey:HGTextInspection];
        BOOL copied = path.length && [self copyText:path rich:nil markdown:nil];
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
