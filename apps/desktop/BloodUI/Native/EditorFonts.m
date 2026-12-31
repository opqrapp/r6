#import "InputView.h"

@implementation HGInputView (EditorFonts)
- (void)pickEditorFont:(NSMenuItem *)sender {
    if (![self send:(HGEvent){.op = HGApplyFont} text:sender.representedObject]) NSBeep();
}
@end

void showEditorFonts(HGInputView *view, NSString *current) {
    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"R6ProductName"] ?: @"닷빔";
    NSMutableArray *titles = [NSMutableArray arrayWithObject:[name stringByAppendingString:@" 기본"]];
    NSArray *families = [NSFontManager.sharedFontManager.availableFontFamilies
                         sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    for (NSString *family in families) {
        if (family.length && ![family hasPrefix:@"."] && ![family containsString:@"/"]) [titles addObject:family];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:titles options:0 error:nil];
    if (data && hg_present_fonts(view.handle, data.bytes, data.length)) {
        [view scheduleMotion];
        [view paint];
        return;
    }
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"편집기 글꼴"];
    menu.autoenablesItems = NO;
    void (^add)(NSString *, NSString *) = ^(NSString *family, NSString *title) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(pickEditorFont:) keyEquivalent:@""];
        item.target = view;
        item.representedObject = family;
        item.state = [family isEqual:current] ? NSControlStateValueOn : NSControlStateValueOff;
    };
    add(@"", titles.firstObject);
    [menu addItem:NSMenuItem.separatorItem];
    for (NSUInteger i = 1; i < titles.count; ++i) add(titles[i], titles[i]);
    NSPoint point = [view convertPoint:view.window.mouseLocationOutsideOfEventStream fromView:nil];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}
