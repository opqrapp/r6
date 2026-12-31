#pragma once
#import <AppKit/AppKit.h>
#import "UI3Cursors.h"

// A drag can still target the source view after leaving its window.
static BOOL DeskUIPointerInside(NSView *view) {
    NSWindow *window = view.window;
    if (!window.keyWindow || !NSApp.active) return NO;
    NSPoint location = NSEvent.mouseLocation;
    NSPoint p = [view convertPoint:[window convertPointFromScreen:location] fromView:nil];
    return NSPointInRect(p, view.visibleRect) &&
        [NSWindow windowNumberAtPoint:location belowWindowWithWindowNumber:0] == window.windowNumber;
}

// Both hosts call this on the AppKit thread. Cache one image per 32 pt
// component. Hotspots are measured from the top left of the untrimmed frame.
static NSCursor *DeskUICursor(NSCursor *system) {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    if (workspace.accessibilityDisplayShouldIncreaseContrast || workspace.voiceOverEnabled) return system;
    static NSMapTable<NSCursor *, NSCursor *> *cache;
    if (!cache) cache = [NSMapTable strongToStrongObjectsMapTable];
    NSCursor *cached = [cache objectForKey:system];
    if (cached) return cached;
    NSPoint tip = NSMakePoint(16, 16);
    NSString *png;
    if (system == NSCursor.arrowCursor) {
        png = deskui_cursor_black;
        tip = NSMakePoint(4, 4);
    } else if (system == NSCursor.pointingHandCursor) {
        png = deskui_cursor_click;
        tip = NSMakePoint(16, 6);
    } else if (system == NSCursor.operationNotAllowedCursor) {
        png = deskui_cursor_not_allowed;
        tip = NSMakePoint(4, 4);
    } else if (system == NSCursor.dragCopyCursor) {
        png = deskui_cursor_duplicate;
        tip = NSMakePoint(8, 8);
    } else if (system == NSCursor.IBeamCursor) png = deskui_cursor_text;
    else if (system == NSCursor.resizeLeftRightCursor) png = deskui_cursor_resize;
    else if (system == NSCursor.resizeUpDownCursor) png = deskui_cursor_resize_v;
    else if (system == NSCursor.openHandCursor) png = deskui_cursor_hand_new;
    else if (system == NSCursor.closedHandCursor) png = deskui_cursor_hand_press;
    else return system;

    NSData *data = [[NSData alloc] initWithBase64EncodedString:png options:0];
    NSImage *image = data ? [[NSImage alloc] initWithData:data] : nil;
    if (!image) return system;
    image.size = NSMakeSize(32, 32);
    NSCursor *cursor = [[NSCursor alloc] initWithImage:image hotSpot:tip] ?: system;
    [cache setObject:cursor forKey:system];
    return cursor;
}
