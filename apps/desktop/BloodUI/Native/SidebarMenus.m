#import "../../../../packages/desktop-ui/Resources/DeskUIIconMask.h"
#import "InputView.h"

@implementation HGInputView (SidebarMenus)
- (void)performSidebarAction:(NSMenuItem *)item {
    NSDictionary *choice = item.representedObject;
    HGEvent event = {.op = item.tag, .a = [choice[@"a"] unsignedLongLongValue],
                     .b = [choice[@"b"] unsignedLongLongValue]};
    if (![self send:event text:nil]) NSBeep();
}
@end

// Blood owns the available commands and their states. AppKit tracks the
// pop-up so keyboard navigation, dismissal and VoiceOver use the OS menu.
void showSidebarMenu(HGInputView *view, NSString *payload) {
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding]
                                                   options:0 error:nil];
    if (![rows isKindOfClass:NSArray.class] || !rows.count) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    for (NSDictionary *row in rows) {
        NSString *title = row[@"title"];
        if (!title.length) {
            [menu addItem:NSMenuItem.separatorItem];
            continue;
        }
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(performCommand:) keyEquivalent:@""];
        item.target = view;
        HGAction op = [row[@"op"] unsignedLongLongValue];
        item.tag = op;
        item.representedObject = row[@"a"];
        item.enabled = [row[@"enabled"] boolValue];
        BOOL dockAction = op == HGRestoreDock || op == HGExpandDock || op == HGDockAbove ||
                          op == HGDockBelow || op == HGMoveDock || op == HGReorderDock;
        if ([row[@"b"] unsignedLongLongValue] || dockAction) {
            item.action = @selector(performSidebarAction:);
            item.representedObject = row;
        }
        NSString *symbol = row[@"symbol"];
        if (symbol.length) item.image = DeskUIIconTemplate(symbol);
        if (op == HGCut || op == HGPaste || op == HGCopy) {
            item.action = @selector(performEdit:);
            item.enabled = [view canEditExplorer:op];
        }
        item.state = [row[@"checked"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    NSPoint point = [view convertPoint:view.window.mouseLocationOutsideOfEventStream fromView:nil];
    if (NSApp.currentEvent.type == NSEventTypeKeyDown) {
        NSRect focus = [view.window convertRectFromScreen:[[view accessibilityFocusedUIElement] accessibilityFrame]];
        point = [view convertPoint:NSMakePoint(NSMinX(focus), NSMidY(focus)) fromView:nil];
    }
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}
