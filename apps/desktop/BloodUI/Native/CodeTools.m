#import "InputView.h"

@implementation HGInputView (CodeTools)

- (void)chooseCodeLanguage:(NSMenuItem *)sender {
    NSDictionary *choice = sender.representedObject;
    HGEvent event = {.op = HGChooseLanguage, .a = [choice[@"document"] unsignedLongLongValue],
                     .b = [choice[@"row"] unsignedLongLongValue]};
    if (![self send:event text:choice[@"language"]]) NSBeep();
}
@end

void showCodeLanguages(HGInputView *view, NSString *payload) {
    NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *model = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![model isKindOfClass:NSDictionary.class] || ![model[@"items"] isKindOfClass:NSArray.class]) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"코드 언어"];
    menu.autoenablesItems = NO;
    NSString *current = model[@"current"];
    void (^add)(NSString *, NSString *) = ^(NSString *language, NSString *title) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(chooseCodeLanguage:) keyEquivalent:@""];
        item.target = view;
        item.representedObject = @{@"document": model[@"document"], @"row": model[@"row"], @"language": language};
        item.state = [language isEqualToString:current] ? NSControlStateValueOn : NSControlStateValueOff;
    };
    add(@"", @"일반 텍스트");
    NSArray *items = model[@"items"];
    if (current.length && ![[items valueForKey:@"id"] containsObject:current]) {
        add(current, [current stringByAppendingString:@" (미지원)"]);
    }
    [menu addItem:NSMenuItem.separatorItem];
    for (NSDictionary *item in items) add(item[@"id"], item[@"title"]);
    NSPoint point = NSMakePoint([model[@"x"] doubleValue], [model[@"y"] doubleValue]);
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}
