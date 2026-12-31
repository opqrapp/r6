#import "InputView.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

extern uint64_t dp_begin_image_paste(uint64_t document, const void *data, const void *identifier,
                                     void (^completion)(uint64_t ticket, NSString *error));
extern void dp_cancel_image_paste(uint64_t ticket);
static char ticketKey;

static NSArray<NSPasteboardType> *formats(void) {
    return @[UTTypePNG.identifier, UTTypeJPEG.identifier, UTTypeTIFF.identifier];
}

static NSString *singleImage(NSPasteboard *board) {
    NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
    if (items.count != 1 || [items.firstObject.types containsObject:NSPasteboardTypeFileURL]) return nil;
    return [items.firstObject availableTypeFromArray:formats()];
}

@implementation HGInputView (ClipboardPicture)

// Inspect only advertised types when the palette opens. Image bytes are
// read only when the user actually invokes the paste command.
- (void)refreshPaletteImage {
    if (!objc_getAssociatedObject(self, &ticketKey) && singleImage(NSPasteboard.generalPasteboard))
        hg_action(self.handle, HGPalettePaste, 0, 0, 0, 0, 0, 0, NULL, 0);
}

- (BOOL)canPastePicture:(NSPasteboard *)board {
    return !objc_getAssociatedObject(self, &ticketKey) && hg_query(self.handle, HGWritable) &&
           hg_query(self.handle, HGDocument) && !hg_query(self.handle, HGField) &&
           !hg_query(self.handle, HGIsFileWindow) && singleImage(board) != nil;
}

- (BOOL)cancelPicture {
    NSNumber *ticket = objc_getAssociatedObject(self, &ticketKey);
    if (!ticket) return NO;
    objc_setAssociatedObject(self, &ticketKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dp_cancel_image_paste(ticket.unsignedLongLongValue);
    self.window.subtitle = @"";
    return YES;
}

- (BOOL)preparingPicture {
    return objc_getAssociatedObject(self, &ticketKey) != nil;
}

- (BOOL)preferPicture:(NSPasteboard *)board {
    return [board availableTypeFromArray:formats()] && ![board stringForType:NSPasteboardTypeString].length;
}

- (void)beginPicture {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSInteger change = board.changeCount;
    NSString *identifier = singleImage(board);
    const uint64_t document = hg_query(self.handle, HGDocument);
    NSData *data = identifier ? [board dataForType:identifier] : nil;
    if (!data.length || board.changeCount != change || ![self canPastePicture:board]) {
        self.window.subtitle = @"PNG, JPEG 또는 TIFF 이미지 한 장만 복사해 주세요.";
        return;
    }
    NSRange where = self.selectedRange;
    __weak HGInputView *weakView = self;
    uint64_t ticket = dp_begin_image_paste(document, (__bridge void *)data, (__bridge void *)identifier,
        ^(uint64_t key, NSString *error) {
            HGInputView *view = weakView;
            if (!view || [objc_getAssociatedObject(view, &ticketKey) unsignedLongLongValue] != key) return;
            objc_setAssociatedObject(view, &ticketKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.window.subtitle = error ?: @"";
            if (error || view.window.firstResponder != view || !NSEqualRanges(where, view.selectedRange) ||
                hg_query(view.handle, HGDocument) != document || view.hasMarkedText) return;
            if (![view send:(HGEvent){.op = HGInsertImage, .a = key, .b = document} text:nil])
                view.window.subtitle = [view textForKey:HGTextMessage] ?: @"편집 위치나 권한이 바뀌었습니다.";
        });
    if (!ticket) { self.window.subtitle = @"이미지는 128 MiB까지 편집 가능한 문서에 붙여넣을 수 있습니다."; return; }
    objc_setAssociatedObject(self, &ticketKey, @(ticket), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    self.window.subtitle = @"이미지 준비 중 · Esc로 취소";
}
@end
