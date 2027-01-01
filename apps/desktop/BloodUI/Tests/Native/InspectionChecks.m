#import "InputView.h"
#import <assert.h>

static NSEvent *inspectionMouse(HGInputView *view, NSEventType type, NSPoint local) {
    return [NSEvent mouseEventWithType:type location:[view convertPoint:local toView:nil]
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:view.window.windowNumber
        context:nil eventNumber:1 clickCount:1 pressure:0];
}

// Exercise the real title-bar, first responder and pointer paths. Never
// replace the user's general pasteboard while running the native suite.
void checkInspection(HGInputView *view) {
    NSMenu *menu = [NSApp.mainMenu itemWithTitle:@"보기"].submenu;
    NSMenuItem *start = [menu itemWithTag:HGInspectUI];
    NSMenuItem *pin = [menu itemWithTag:HGInspectPoint];
    assert(start && pin && [view validateMenuItem:start] && [view validateMenuItem:pin]);
    NSRange selection = view.selectedRange;
    NSString *body = [view textForKey:HGTextBody];
    uint64_t tab = hg_query(view.handle, HGCurrentTab);
    NSPoint p = NSMakePoint(NSMidX(view.bounds), NSMaxY(view.bounds) - 12);
    [view performCommand:start];
    assert(view.inspecting && !view.inspectionPinned && ![view validateMenuItem:start]);
    [view mouseMoved:inspectionMouse(view, NSEventTypeMouseMoved, p)];
    assert(![view textForKey:HGTextInspection].length);
    [view mouseDown:inspectionMouse(view, NSEventTypeLeftMouseDown, p)];
    assert(view.inspectionPinned && [view textForKey:HGTextInspection].length);
    [view mouseDragged:inspectionMouse(view, NSEventTypeLeftMouseDragged, NSZeroPoint)];
    NSEvent *escape = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:view.window.windowNumber
        context:nil characters:@"\x1b" charactersIgnoringModifiers:@"\x1b" isARepeat:NO keyCode:53];
    [view keyDown:escape];
    [view mouseUp:inspectionMouse(view, NSEventTypeLeftMouseUp, NSZeroPoint)];
    assert(!view.inspecting && ![view textForKey:HGTextInspection].length);
    assert(view.window.firstResponder == view && NSEqualRanges(selection, view.selectedRange));
    assert(hg_query(view.handle, HGCurrentTab) == tab && [body isEqual:[view textForKey:HGTextBody]]);
}
