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
        item.tag = [row[@"op"] integerValue];
        item.representedObject = row[@"a"];
        item.enabled = [row[@"enabled"] boolValue];
        if ([row[@"b"] unsignedLongLongValue] || (item.tag >= 502 && item.tag <= 507)) {
            item.action = @selector(performSidebarAction:);
            item.representedObject = row;
        }
        NSString *symbol = row[@"symbol"];
        if (symbol.length) item.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        if (item.tag == HGCut || item.tag == HGPaste || item.tag == HGCopy) {
            item.action = @selector(performEdit:);
            item.enabled = [view canEditExplorer:item.tag];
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
