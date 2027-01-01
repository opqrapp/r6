#import "InputView.h"
#import "../../../../packages/desktop-ui/Resources/DeskUICursor.h"

@implementation HGInputView (PointerHover)

- (void)magnifyWithEvent:(NSEvent *)event {
    if (self.inspecting) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSEventPhase phase = event.phase;
    uint64_t flags = phase == NSEventPhaseNone ? 3 : 0;
    if (phase & NSEventPhaseBegan) flags |= 1;
    if (phase & NSEventPhaseEnded) flags |= 2;
    if (phase & NSEventPhaseCancelled) flags |= 4;
    uint64_t pane = hg_pane_pinch(self.handle, p.x, p.y, event.magnification, flags);
    if (pane) [self send:(HGEvent){.op = HGZoomPane, .b = pane} text:nil];
}

- (void)cursorUpdate:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    [self cursorAt:p flags:event.modifierFlags];
}

- (void)refreshPopoverCursor {
    // Left-button tracking owns the cursor until mouseUp:. Right-click menus update immediately.
    if (NSEvent.pressedMouseButtons & (1UL << kCGMouseButtonLeft)) return;
    [self refreshPointerCursor];
}

- (void)refreshPointerCursor {
    NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    [self cursorAt:p flags:NSEvent.modifierFlags];
}

- (void)cursorAt:(NSPoint)p flags:(NSEventModifierFlags)flags {
    if (self.inspecting) { [self showPointer:self.inspectionPinned ? NSCursor.arrowCursor : NSCursor.crosshairCursor]; return; }
    if (hg_pane_menu_state(self.handle)) { [self showPointer:NSCursor.arrowCursor]; return; }
    uint64_t kind = hg_editor_cursor(self.handle, p.x, p.y, (flags & NSEventModifierFlagCommand) != 0);
    NSCursor *cursor = kind == 6 ? NSCursor.resizeUpDownCursor : kind == 7 ? NSCursor.openHandCursor :
                       kind == 8 ? NSCursor.closedHandCursor : kind == 5 ? NSCursor.operationNotAllowedCursor : kind == 4 ? NSCursor.dragCopyCursor :
                       kind == 3 ? NSCursor.arrowCursor : kind == 2 ? NSCursor.resizeLeftRightCursor : kind == 1 ? NSCursor.pointingHandCursor :
                       hg_hit(self.handle, p.x, p.y) == UINT64_MAX ? NSCursor.arrowCursor : NSCursor.IBeamCursor;
    [self showPointer:cursor];
}

- (void)showPointer:(NSCursor *)cursor {
    if (DeskUIPointerInside(self)) [cursor set];
}

- (void)dismissControlHint {
    if (!self.trackingControlHint) return;
    self.trackingControlHint = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showControlHint) object:nil];
    if (self.handle && hg_control_hint(self.handle, -1, -1)) [self paint];
}

- (void)showControlHint {
    if (self.inspecting) return;
    if (!self.window.keyWindow || !self.handle || NSEvent.pressedMouseButtons) {
        self.trackingControlHint = NO;
        return;
    }
    NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    self.trackingControlHint = hg_control_hint(self.handle, p.x, p.y);
    if (self.trackingControlHint) [self paint];
}

- (void)mouseEntered:(NSEvent *)event {
    [self mouseMoved:event];
}

- (void)mouseMoved:(NSEvent *)event {
    if (self.inspecting) { [self inspectionPointer:event]; return; }
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    BOOL changed = hg_control_pointer(self.handle, p.x, p.y, false);
    uint64_t menu = hg_pane_menu_state(self.handle);
    if (menu == 2) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settleMenuHover) object:nil];
        [self performSelector:@selector(settleMenuHover) withObject:nil afterDelay:0.24];
    }
    [self cursorUpdate:event];
    if (changed || menu) [self dismissControlHint];
    if (!menu && !self.trackingControlHint && [self textForKey:HGTextPointerHelp].length) {
        self.trackingControlHint = YES;
        [self performSelector:@selector(showControlHint) withObject:nil afterDelay:0.15];
    }
    BOOL updated = hg_hover_image(self.handle, menu ? -1 : p.x, menu ? -1 : p.y);
    if (updated || changed) [self paint];
}

- (void)settleMenuHover {
    if (self.inspecting) return;
    if (!self.window.keyWindow || !self.handle || hg_pane_menu_state(self.handle) != 2) return;
    NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    if (hg_control_pointer(self.handle, p.x, p.y, false)) [self paint];
}

- (void)mouseExited:(NSEvent *)event {
    if (self.inspecting) return;
    [self dismissControlHint];
    BOOL changed = hg_control_pointer(self.handle, -1, -1, false);
    if (hg_hover_image(self.handle, -1, -1) || changed) [self paint];
}

- (void)scrollWheel:(NSEvent *)event {
    if (self.inspecting) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    double delta = event.scrollingDeltaY;
    if (fabs(event.scrollingDeltaX) > fabs(delta) &&
        (hg_horizontal_format_menu(self.handle, p.x, p.y) || hg_tab_strip(self.handle, p.x, p.y))) {
        delta = event.scrollingDeltaX;
    }
    [self send:(HGEvent){.op = HGScroll, .a = event.hasPreciseScrollingDeltas,
                         .b = (uint64_t)MAX(0, p.y), .x = p.x, .y = delta} text:nil];
}

@end
