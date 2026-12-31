#import "InputView.h"
#import "ShortcutInput.h"

static NSPasteboardType const outlineType = @"com.opqrapp.pado.rich-text";

static BOOL shortcutOwnsClipboard(uint64_t handle) {
    return hg_query(handle, HGShortcutFocus) && hg_query(handle, HGField) == 0;
}

// Shared with main_menu_state in Scene/queries.blood.
typedef NS_OPTIONS(uint64_t, HGMenuState) {
    HGSidebarVisible = 1 << 0,
    HGInboxVisible = 1 << 1,
    HGDiscussionVisible = 1 << 2,
    HGAccountPresent = 1 << 3,
    HGMultiplePanes = 1 << 4,
    HGMultipleTabs = 1 << 5,
    HGBranchPinned = 1 << 6,
    HGNewDocument = 1 << 7,
    HGNewCollection = 1 << 8,
};

@implementation HGInputView (Commands)

- (NSString *)textForKey:(uint64_t)key {
    uint8_t scratch[512];
    uint64_t length = hg_text(self.handle, key, scratch, sizeof(scratch));
    if (blood_last_trap_code() || length > NSIntegerMax) return nil;
    if (length <= sizeof(scratch)) {
        return [[NSString alloc] initWithBytes:scratch length:length encoding:NSUTF8StringEncoding];
    }
    NSMutableData *data = [NSMutableData dataWithLength:length];
    if (hg_text(self.handle, key, data.mutableBytes, length) != length) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

- (BOOL)prepareWordQuery {
    // A multiline commit may move split rows past children. Query Cocoa only
    // after Blood settles the mark, just as for reading the copy selection.
    return !self.hasMarkedText || [self send:(HGEvent){.op = HGCopy} text:nil];
}

- (BOOL)handleCommand:(SEL)selector {
    NSString *name = NSStringFromSelector(selector);
    BOOL extend = [name hasSuffix:@"AndModifySelection:"];
    if (extend) name = [name stringByReplacingOccurrencesOfString:@"AndModifySelection:" withString:@":"];

    // The input source can map one physical key to different Cocoa selectors.
    static NSDictionary<NSString *, NSNumber *> *motion, *visual, *deletion, *editing;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        motion = @{
            @"moveLeft:": @0, @"moveBackward:": @0, @"moveRight:": @1, @"moveForward:": @1,
            @"moveToBeginningOfDocument:": @2, @"moveToEndOfDocument:": @3,
            @"moveToBeginningOfParagraph:": @4, @"moveParagraphBackward:": @4,
            @"moveToEndOfParagraph:": @5, @"moveParagraphForward:": @5
        };
        visual = @{
            @"moveUp:": @0, @"moveDown:": @1,
            @"moveToBeginningOfLine:": @2, @"moveToLeftEndOfLine:": @2,
            @"moveToEndOfLine:": @3, @"moveToRightEndOfLine:": @3,
            @"moveWordLeft:": @4, @"moveWordBackward:": @4,
            @"moveWordRight:": @5, @"moveWordForward:": @5
        };
        deletion = @{
            @"deleteToBeginningOfLine:": @2, @"deleteToEndOfLine:": @3,
            @"deleteWordBackward:": @4, @"deleteWordForward:": @5
        };
        editing = @{
            @"insertNewline:": @(HGNewline), @"insertNewlineIgnoringFieldEditor:": @(HGNewline),
            @"insertLineBreak:": @(HGNewline), @"insertTab:": @(HGTab), @"insertBacktab:": @(HGTab),
            @"deleteBackward:": @(HGDeleteBackward), @"deleteForward:": @(HGDeleteForward),
            @"cancelOperation:": @(HGCancel), @"selectAll:": @(HGSelectAll)
        };
    });

    HGEvent event = {.b = extend, .c = UINT64_MAX};
    if (motion[name]) {
        event.op = HGMove;
        event.a = motion[name].unsignedLongLongValue;
    } else if (visual[name] || deletion[name]) {
        event.op = visual[name] ? HGVisualMove : HGDeleteTo;
        event.a = (visual[name] ?: deletion[name]).unsignedLongLongValue;
        if (event.a == 4 || event.a == 5) {
            if (![self prepareWordQuery]) return YES;
            NSUInteger start = hg_query(self.handle, HGActiveEnd);
            NSString *text = [self textForKey:0];
            if (!text || start > text.length) return YES;
            NSAttributedString *source = [[NSAttributedString alloc] initWithString:text];
            event.c = [source nextWordFromIndex:start forward:event.a == 5];
        }
    } else if (editing[name]) {
        event.op = editing[name].unsignedLongLongValue;
        if (event.op == HGTab) event.a = selector == @selector(insertBacktab:);
        if (event.op == HGDeleteBackward || event.op == HGDeleteForward) event.a = UINT64_MAX;
    } else {
        return NO;
    }
    if (![self send:event text:nil] && event.op == HGNewline) NSBeep();
    return YES;
}

- (void)performCommand:(NSMenuItem *)item {
    if (item.tag == 115 && hg_query(self.handle, 20)) { [self send:(HGEvent){.op = 629} text:nil]; return; }
    if (item.tag == 101 && (hg_query(self.handle, 20) || hg_query(self.handle, 74))) { [self.window performClose:nil]; return; }
    uint64_t a = [item.representedObject unsignedLongLongValue];
    if (![self send:(HGEvent){.op = item.tag, .a = a} text:nil]) NSBeep();
}

- (BOOL)copyText:(NSString *)text rich:(NSString *)rich {
    NSPasteboardItem *item = [NSPasteboardItem new];
    if (![item setString:text forType:NSPasteboardTypeString]) return NO;
    if (rich.length && ![item setString:rich forType:outlineType]) return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    return [board writeObjects:@[item]];
}

- (void)rowClipboard:(NSMenuItem *)item {
    if (shortcutOwnsClipboard(self.handle)) return;
    if (hg_query(self.handle, HGField) || ![self send:(HGEvent){.op = HGCopy} text:nil]) return;
    if (item.tag == 58) {
        NSString *text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        if (text) [self send:(HGEvent){.op = 58} text:text];
        return;
    }
    NSString *rich = [self textForKey:7];
    if (!rich.length || ![self copyText:[self textForKey:8] rich:rich]) { NSBeep(); return; }
    if (item.tag == 57) [self send:(HGEvent){.op = 57} text:nil];
}

- (void)performEdit:(NSMenuItem *)item {
    if (shortcutOwnsClipboard(self.handle)) return;
    HGAction action = item.tag;
    if ([self performExplorerEdit:action]) return;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if (action == HGCopy || action == HGCut) {
        if (![self send:(HGEvent){.op = HGCopy} text:nil]) return;
        NSString *selection = [self textForKey:1];
        if (!selection.length && !hg_query(self.handle, 29)) return;
        if (![self copyText:selection rich:[self textForKey:6]]) {
            NSBeep();
            return;
        }
        // A cut may remove text only after the pasteboard accepted it.
        if (action == HGCopy) return;
    }
    NSString *text = nil;
    if (action == HGPaste) {
        if (!hg_query(self.handle, HGField)) {
            NSString *rich = [board stringForType:outlineType];
            if (rich.length && [self send:(HGEvent){.op = 56} text:rich]) return;
            if ([self preferPicture:board]) {
                if (![self send:(HGEvent){.op = 622} text:nil]) NSBeep();
                return;
            }
        }
        text = [board stringForType:NSPasteboardTypeString];
        if (!text) return;
    }
    if (![self send:(HGEvent){.op = action} text:text]) NSBeep();
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if ((item.action == @selector(performEdit:) || item.action == @selector(rowClipboard:) ||
         (item.action == @selector(performCommand:) && item.tag == 622)) &&
        shortcutOwnsClipboard(self.handle)) return NO;
#ifndef R6_RELEASE
    if (item.action == @selector(openFindExample:)) return dp_find_example_available() && hg_query(self.handle, HGReady) == 1;
    if (dp_find_example_active()) {
        if (item.action == @selector(chooseOutline:) || item.tag == 250) return NO;
        if (item.action == @selector(performCommand:) && [@[@142,@143,@145,@186,@629] containsObject:@(item.tag)])
            return NO;
    }
#endif
    if (hg_query(self.handle, 74) && item.action != @selector(performEdit:))
        return item.action == @selector(performCommand:) && item.tag == 101;
    if (item.action == @selector(chooseOutline:)) return hg_query(self.handle, HGReady) != 0;
    if (item.action == @selector(performCommand:)) {
        if (!hg_query(self.handle, HGReady)) return NO;
        if (item.tag == 590) {
            item.title = hg_query(self.handle, 66) ? @"완료된 항목 보기" : @"완료된 항목 숨기기";
        }
        if (item.tag == 40 || item.tag == 599 || item.tag == 183 || item.tag == 184) {
            if (!hg_query(self.handle, 14) || hg_query(self.handle, HGField) != 0) return NO;
        }
        if (item.tag >= 590 && item.tag <= 593 && hg_query(self.handle, HGField) != 0) return NO;
        if (item.tag == 622) return [self canPastePicture:NSPasteboard.generalPasteboard];
        if (item.tag == 621) return hg_query(self.handle, 33) == 1;
        if (item.tag == 187 && hg_query(self.handle, 35)) return NO;
        if (item.tag == 629 || (item.tag == 115 && hg_query(self.handle, 20))) return YES;
        if (hg_query(self.handle, 20) && item.tag >= 100 &&
            ![@[@101,@118,@140,@141,@143,@147,@148,@153,@187,@590,@591,@592,@593,@599] containsObject:@(item.tag)]) return NO;
        uint64_t option = [item.representedObject unsignedLongLongValue];
        switch (item.tag) {
            case 720: case 723: return hg_query(self.handle, HGDocument) != 0;
            case 721: case 722: case 724: return hg_query(self.handle, 87) == 1;
            case 115: case 142: return (hg_query(self.handle, 84) & HGNewDocument) != 0;
            case 116: return (hg_query(self.handle, 84) & HGNewCollection) != 0;
            case 250: return (hg_query(self.handle, 84) & HGAccountPresent) != 0;
            case 594:
                item.title = hg_query(self.handle, 84) & HGSidebarVisible ? @"사이드바 가리기" : @"사이드바 보기";
                break;
            case 109:
                if (option == 5)
                    item.title = hg_query(self.handle, 84) & HGInboxVisible ? @"인박스 가리기" : @"인박스 보기";
                if (option == 7) {
                    item.title = hg_query(self.handle, 84) & HGDiscussionVisible ? @"문서 토의 가리기" : @"문서 토의 보기";
                    return hg_query(self.handle, HGDocument) != 0;
                }
                break;
            case 600:
                item.title = hg_query(self.handle, 84) & HGBranchPinned ?
                    @"이 가지를 즐겨찾기에서 제거" : @"이 가지를 즐겨찾기에 추가";
                return hg_query(self.handle, HGDocument) != 0 && !hg_query(self.handle, 76);
            case 107: case 108:
                if (option == 0) return (hg_query(self.handle, 84) & HGMultipleTabs) != 0;
                break;
            case 104: case 273: case 603:
                return (hg_query(self.handle, 84) & HGMultiplePanes) != 0;
        }
        if (item.tag == 118 && option >= 20 && option <= 22)
            item.state = !hg_query(self.handle, 72) && hg_query(self.handle, 70) == option - 20 ? NSControlStateValueOn : NSControlStateValueOff;
        if (item.tag == 118 && option == 1)
            item.state = hg_query(self.handle, 72) ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    if (item.action != @selector(performEdit:)) return YES;
    if (hg_query(self.handle, 28) && (item.tag == HGCopy || item.tag == HGCut ||
        item.tag == HGPaste || item.tag == HGSelectAll)) return [self canEditExplorer:item.tag];
    switch (item.tag) {
        case HGUndo: return [self preparingPicture] || hg_query(self.handle, HGCanUndo) != 0;
        case HGRedo: return hg_query(self.handle, HGCanRedo) != 0;
        case HGCopy:
        case HGCut: return self.selectedRange.length != 0 || hg_query(self.handle, 29);
        case HGPaste:
            return [NSPasteboard.generalPasteboard availableTypeFromArray:@[NSPasteboardTypeString]] != nil ||
                   [self canPastePicture:NSPasteboard.generalPasteboard];
        default: return YES;
    }
}
@end
