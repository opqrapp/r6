#pragma once
#import <AppKit/AppKit.h>

// A drag can still target the source view after leaving its window.
static BOOL DeskUIPointerInside(NSView *view) {
    NSWindow *window = view.window;
    if (!window.keyWindow || !NSApp.active) return NO;
    NSPoint location = NSEvent.mouseLocation;
    NSPoint p = [view convertPoint:[window convertPointFromScreen:location] fromView:nil];
    return NSPointInRect(p, view.visibleRect) &&
        [NSWindow windowNumberAtPoint:location belowWindowWithWindowNumber:0] == window.windowNumber;
}
