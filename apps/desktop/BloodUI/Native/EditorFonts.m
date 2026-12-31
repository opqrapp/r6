#import "InputView.h"

@implementation HGInputView (EditorFonts)
- (void)pickEditorFont:(NSMenuItem *)sender {
    if (![self send:(HGEvent){.op = HGApplyFont} text:sender.representedObject]) NSBeep();
}
@end

void showEditorFonts(HGInputView *view, NSString *current) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"편집기 글꼴"];
    menu.autoenablesItems = NO;
    NSArray *families = [NSFontManager.sharedFontManager.availableFontFamilies
                         sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    void (^add)(NSString *, NSString *) = ^(NSString *family, NSString *title) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(pickEditorFont:) keyEquivalent:@""];
        item.target = view;
        item.representedObject = family;
        item.state = [family isEqual:current] ? NSControlStateValueOn : NSControlStateValueOff;
    };
    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"R6ProductName"] ?: @"닷빔";
    add(@"", [name stringByAppendingString:@" 기본"]);
    [menu addItem:NSMenuItem.separatorItem];
    for (NSString *family in families) {
        if (family.length && ![family hasPrefix:@"."] && ![family containsString:@"/"]) add(family, family);
    }
    NSPoint point = [view convertPoint:view.window.mouseLocationOutsideOfEventStream fromView:nil];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}
