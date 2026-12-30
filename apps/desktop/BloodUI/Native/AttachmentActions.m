#import "InputView.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation HGInputView (AttachmentActions)

- (void)chooseAttachmentAction:(NSMenuItem *)item {
    HGEvent event = {.op = item.tag, .a = [item.representedObject unsignedLongLongValue]};
    if (![self send:event text:nil]) NSBeep();
}
@end

static void showAttachmentMenu(HGInputView *view, NSString *payload) {
    NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *model = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![model isKindOfClass:NSDictionary.class]) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"첨부"];
    menu.autoenablesItems = NO;
    void (^add)(NSString *, NSInteger, NSUInteger) = ^(NSString *title, NSInteger op, NSUInteger a) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(chooseAttachmentAction:) keyEquivalent:@""];
        item.target = view;
        item.tag = op;
        item.representedObject = @(a);
        if (op == 298 && [model[@"automatic"] boolValue]) item.state = NSControlStateValueOn;
    };
    add(@"첨부 열기", 299, 0);
    if ([model[@"image"] boolValue]) add(@"이미지 복사", 299, 1);
    add(@"사본 저장…", 299, 2);
    if ([model[@"writable"] boolValue]) {
        [menu addItem:NSMenuItem.separatorItem];
        add(@"너비 조절…", 295, 0);
        add(@"자동 너비", 298, 0);
        add(@"설명 편집…", 296, 0);
        add(@"표시 설정…", 297, 0);
    }
    NSPoint point = NSMakePoint([model[@"x"] doubleValue], [model[@"y"] doubleValue]);
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

static BOOL copyAttachmentImage(NSURL *file) {
    NSNumber *size;
    if (![file getResourceValue:&size forKey:NSURLFileSizeKey error:nil] ||
        !size || size.unsignedLongLongValue > (128ull << 20)) return NO;
    NSData *bytes = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nil];
    if (!bytes.length || bytes.length != size.unsignedLongLongValue) return NO;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)bytes, NULL);
    if (!source) return NO;
    NSString *identifier = [(__bridge NSString *)CGImageSourceGetType(source) copy];
    CFRelease(source);
    if (!identifier || ![[UTType typeWithIdentifier:identifier] conformsToType:UTTypeImage]) return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    return [board setData:bytes forType:identifier];
}

void handleAttachmentEffect(HGInputView *view, uint64_t effect, NSString *payload) {
    if (effect == 205) return showAttachmentMenu(view, payload);
    if (!payload.isAbsolutePath) return;
    NSURL *file = [NSURL fileURLWithPath:payload];
    if (effect == 206) {
        if (!copyAttachmentImage(file)) NSBeep();
        finishAttachment(file, nil);
        return;
    }
    saveAttachment(view, file);
}
