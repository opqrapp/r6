#import "InputView.h"

// Resolve the visible window on every pointer update, including release.
// The session handle is never exposed to a pasteboard or to another app.
HGInputView *explorerDestination(HGInputView *source, HGEvent *event, NSPoint press) {
    if (!source.window || !hg_explorer_drag(source.handle)) return nil;
    NSPoint p = event->op == HGDragTick ? source.window.mouseLocationOutsideOfEventStream :
                [source convertPoint:NSMakePoint(event->x, event->y) toView:nil];
    if (event->op == HGDrag && hg_query(source.handle, HGDragStatus) == 1 &&
        hypot(event->x - press.x, event->y - press.y) < 4.0) return nil;
    NSPoint screen = [source.window convertPointToScreen:p];
    NSInteger number = [NSWindow windowNumberAtPoint:screen belowWindowWithWindowNumber:0];
    if (number == source.window.windowNumber) return nil;
    // Never reinterpret an obscured point as a drop on the source window.
    event->d = UINT64_MAX;
    NSWindow *window = [NSApp windowWithWindowNumber:number];
    if (!window.visible || window.miniaturized || window.ignoresMouseEvents || !window.onActiveSpace ||
        window.attachedSheet || ![window.initialFirstResponder isKindOfClass:HGInputView.class]) return nil;
    HGInputView *view = (HGInputView *)window.initialFirstResponder;
    if (view.window != window || view.sessionHandle != source.sessionHandle ||
        view.workspaceID == source.workspaceID || view.workspaceID >= UINT64_MAX - 1) return nil;
    NSPoint local = [view convertPoint:[window convertPointFromScreen:screen] fromView:nil];
    if (!NSPointInRect(local, view.bounds)) return nil;
    event->d = view.workspaceID + 1;
    event->x = local.x;
    event->y = local.y;
    return view;
}
