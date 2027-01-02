#import "InputView.h"
#import "LocalLinks.h"
#import "PasteboardText.h"

// A key queued during restore may reach the responder chain after the editor is ready.
static BOOL documentCommandReady(HGInputView *view) {
    if (view.inspecting) return NO;
    NSEvent *event = NSApp.currentEvent;
    return hg_query(view.handle, HGReady) == 1 &&
        (event.type != NSEventTypeKeyDown || ![view predatesInputTarget:event]);
}

static BOOL shortcutOwnsClipboard(uint64_t handle) {
    return hg_query(handle, HGShortcutFocus) && hg_query(handle, HGField) == HGIdle;
}

static BOOL allowedInFileWindow(HGAction op) {
    switch (op) {
        case HGEditRow: case HGSetStyle: case HGToggleTask: case HGFold: case HGFindNext:
        case HGInlineStyle: case HGPlaceSelection: case HGSetLanguage: case HGFocusBranch:
        case HGSelectRelative: case HGAddSibling: case HGToggleFold: case HGClearStyle:
        case HGSplitCode: case HGIndent: case HGOutdent: case HGPasteRich: case HGDeleteRows: case HGPasteRows:
        case HGCloseTab: case HGSetting: case HGSave: case HGSaveAs: case HGExportOutline:
        case HGFind: case HGReplaceInDocument: case HGEditLink: case HGLanguages: case HGReloadFile:
        case HGToggleCompleted: case HGSelectText: case HGOutlineMode: case HGFocusOut: case HGNewRow:
            return YES;
        default:
            return NO;
    }
}

static void updateAppearanceState(NSMenuItem *item, uint64_t handle, HGSettingOption option) {
    HGAppearanceMode mode;
    switch (option) {
        case HGSettingSystem: mode = HGAppearanceSystem; break;
        case HGSettingLight: mode = HGAppearanceLight; break;
        case HGSettingDark: mode = HGAppearanceDark; break;
        case HGSettingNightWriting:
            item.state = hg_query(handle, HGWritingMode) ? NSControlStateValueOn : NSControlStateValueOff;
            return;
        default: return;
    }
    BOOL selected = !hg_query(handle, HGWritingMode) && hg_query(handle, HGThemeMode) == mode;
    item.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
}

@implementation HGInputView (Commands)

- (NSString *)textForKey:(HGTextKey)key {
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
            @"moveLeft:": @(HGMoveBackward), @"moveBackward:": @(HGMoveBackward), @"moveRight:": @(HGMoveForward), @"moveForward:": @(HGMoveForward),
            @"moveToBeginningOfDocument:": @(HGMoveDocumentStart), @"moveToEndOfDocument:": @(HGMoveDocumentEnd),
            @"moveToBeginningOfParagraph:": @(HGMoveParagraphStart), @"moveParagraphBackward:": @(HGMoveParagraphStart),
            @"moveToEndOfParagraph:": @(HGMoveParagraphEnd), @"moveParagraphForward:": @(HGMoveParagraphEnd)
        };
        visual = @{
            @"moveUp:": @(HGVisualUp), @"moveDown:": @(HGVisualDown),
            @"moveToBeginningOfLine:": @(HGVisualLineStart), @"moveToLeftEndOfLine:": @(HGVisualLineStart),
            @"moveToEndOfLine:": @(HGVisualLineEnd), @"moveToRightEndOfLine:": @(HGVisualLineEnd),
            @"moveWordLeft:": @(HGVisualWordBackward), @"moveWordBackward:": @(HGVisualWordBackward),
            @"moveWordRight:": @(HGVisualWordForward), @"moveWordForward:": @(HGVisualWordForward)
        };
        deletion = @{
            @"deleteToBeginningOfLine:": @(HGVisualLineStart), @"deleteToEndOfLine:": @(HGVisualLineEnd),
            @"deleteWordBackward:": @(HGVisualWordBackward), @"deleteWordForward:": @(HGVisualWordForward)
        };
        editing = @{
            @"insertNewline:": @(HGNewline), @"insertNewlineIgnoringFieldEditor:": @(HGNewline),
            @"insertLineBreak:": @(HGNewline), @"insertTab:": @(HGTab), @"insertBacktab:": @(HGTab),
            @"deleteBackward:": @(HGDeleteBackward), @"deleteForward:": @(HGDeleteForward),
            @"cancelOperation:": @(HGCancel), @"selectAll:": @(HGSelectAll)
        };
    });

    HGEvent event = {.b = extend ? HGExtendSelection : HGMoveCaret, .c = UINT64_MAX};
    if (motion[name]) {
        event.op = HGMove;
        event.a = motion[name].unsignedLongLongValue;
    } else if (visual[name] || deletion[name]) {
        event.op = visual[name] ? HGVisualMove : HGDeleteTo;
        event.a = (visual[name] ?: deletion[name]).unsignedLongLongValue;
        if (event.a == HGVisualWordBackward || event.a == HGVisualWordForward) {
            if (![self prepareWordQuery]) return YES;
            // Scrolling can leave the insertion point in a different section from the mouse.
            HGQuery origin = extend ? HGWordActiveEnd :
                (event.a == HGVisualWordBackward ? HGWordSelectionStart : HGWordSelectionEnd);
            NSUInteger start = hg_query(self.handle, origin);
            NSString *text = [self textForKey:HGTextWordBody];
            if (!text || start > text.length) return YES;
            NSAttributedString *source = [[NSAttributedString alloc] initWithString:text];
            event.c = [source nextWordFromIndex:start forward:event.a == HGVisualWordForward];
        }
    } else if (editing[name]) {
        event.op = editing[name].unsignedLongLongValue;
        if (event.op == HGTab) event.a = selector == @selector(insertBacktab:);
        if (event.op == HGNewline) {
            NSEvent *source = NSApp.currentEvent;
            BOOL down = source.type == NSEventTypeKeyDown;
            if (!fieldAllowsNewline(hg_query(self.handle, HGField), source.type, down ? source.keyCode : 0)) return YES;
            NSEventModifierFlags flags = down ? source.modifierFlags &
                (NSEventModifierFlagShift | NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl) : 0;
            if (flags == NSEventModifierFlagShift) event.a = HGShiftReturn;
            if (flags == NSEventModifierFlagOption) event.a = HGOptionReturn;
        }
        if (event.op == HGDeleteBackward || event.op == HGDeleteForward) event.a = UINT64_MAX;
    } else {
        return NO;
    }
    if (![self send:event text:nil] && event.op == HGNewline) NSBeep();
    return YES;
}

- (void)performCommand:(NSMenuItem *)item {
    if ((item.tag == HGInspectUI || item.tag == HGInspectPoint) && !self.canInspect) return;
    if (!documentCommandReady(self)) return;
    if ((item.tag == HGNavigateBack || item.tag == HGNavigateForward) && ![self validateMenuItem:item]) return;
    if (item.tag == HGNewDocument && hg_query(self.handle, HGIsFileWindow)) { [self send:(HGEvent){.op = HGNewFile} text:nil]; return; }
    if (item.tag == HGCloseTab && (hg_query(self.handle, HGIsFileWindow) || hg_query(self.handle, HGGalleryActive))) { [self.window performClose:nil]; return; }
    uint64_t a = [item.representedObject unsignedLongLongValue];
    if (![self send:(HGEvent){.op = item.tag, .a = a} text:nil]) NSBeep();
}

- (BOOL)copyText:(NSString *)text rich:(NSString *)rich markdown:(NSString *)markdown {
    NSPasteboardItem *item = HGCopiedTextItem(text, rich, markdown);
    if (!item) return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    return [board writeObjects:@[item]];
}

- (void)rowClipboard:(NSMenuItem *)item {
    if (!documentCommandReady(self) || shortcutOwnsClipboard(self.handle)) return;
    if (hg_query(self.handle, HGField) || ![self send:(HGEvent){.op = HGCopy} text:nil]) return;
    if (item.tag == HGPasteRows) {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        NSInteger change = board.changeCount;
        NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
        NSString *text = HGOutlinePlainText(items) ?: [board stringForType:NSPasteboardTypeString];
        HGExternalPaste *guard = HGGuardPlainPaste(items, text);
        if (board.changeCount != change) return;
        if (guard) [self pasteLocalLinks:guard plainAction:HGPasteRows];
        else if (text) [self send:(HGEvent){.op = HGPasteRows} text:text];
        return;
    }
    NSString *rich = [self textForKey:HGTextRichRows];
    NSString *markdown = item.tag == HGTextRichRows ? [self textForKey:HGTextMarkdownRows] : nil;
    NSString *text = [self textForKey:HGTextPlainRows];
    if (!rich.length || ![self copyText:text rich:rich markdown:markdown]) { NSBeep(); return; }
    if (item.tag == HGDeleteRows) [self send:(HGEvent){.op = HGDeleteRows} text:nil];
}

// The document only receives opaque references. In particular, do not retry a
// rejected link insertion with the source containing the user's home path.
- (void)commitLocalPaste:(HGExternalPaste *)paste {
    if (!paste.clip.length || !HGSaveLocalLinks(paste.localLinks)) {
        self.window.subtitle = @"이 Mac에 링크를 저장하지 못했습니다.";
        return;
    }
    if (![self send:(HGEvent){.op = HGPasteRich} text:paste.clip]) {
        self.window.subtitle = @"선택한 위치에 로컬 링크를 붙일 수 없습니다.";
    }
}

- (void)pasteLocalLinks:(HGExternalPaste *)paste plainAction:(HGAction)plainAction {
    // Resolve any IME overlay before recording the target of the preview.
    if (![self prepareWordQuery] || self.hasMarkedText) return;
    NSString *target = [self textForKey:HGTextPasteTarget];
    if (!target.length) { NSBeep(); return; }
    if (plainAction == HGPaste && hg_query(self.handle, HGCodeSelection)) {
        if (!paste.plain.length || ![self send:(HGEvent){.op = HGPaste} text:paste.plain]) NSBeep();
        return;
    }
    BOOL plainOnly = paste.blockedLocalPaste || plainAction == HGPasteRows;
    if (!plainOnly && !paste.needsConfirmation) {
        [self commitLocalPaste:paste];
        return;
    }
    __weak HGInputView *weakView = self;
    HGPreviewLocalPaste(self, plainOnly ? nil : paste.preview, ^(BOOL useLinks) {
        HGInputView *view = weakView;
        if (!view || view.window.firstResponder != view) return;
        if (![target isEqual:[view textForKey:HGTextPasteTarget]]) {
            view.window.subtitle = @"문서나 선택이 바뀌어 붙여넣기를 취소했습니다.";
            return;
        }
        if (useLinks) [view commitLocalPaste:paste];
        else if (!paste.plain.length || ![view send:(HGEvent){.op = plainAction} text:paste.plain]) NSBeep();
    });
}

- (void)performEdit:(NSMenuItem *)item {
    if (!documentCommandReady(self) || shortcutOwnsClipboard(self.handle)) return;
    HGAction action = item.tag;
    if ([self performExplorerEdit:action]) return;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if (action == HGCopy || action == HGCut) {
        if (![self send:(HGEvent){.op = HGCopy} text:nil]) return;
        NSString *selection = [self textForKey:HGTextSelection];
        if (!selection.length && !hg_query(self.handle, HGBranchMode)) return;
        NSString *markdown = action == HGCopy && hg_query(self.handle, HGField) == HGIdle
            ? [self textForKey:HGTextMarkdownSelection] : nil;
        if (![self copyText:selection rich:[self textForKey:HGTextRichSelection] markdown:markdown]) {
            NSBeep();
            return;
        }
        // A cut may remove text only after the pasteboard accepted it.
        if (action == HGCopy) return;
    }
    NSString *text = nil;
    if (action == HGPaste) {
        if (!hg_query(self.handle, HGField)) {
            // Like rowClipboard, settle the IME and resume the offscreen
            // selection before querying code style or binding a preview.
            if (![self send:(HGEvent){.op = HGCopy} text:nil] || self.hasMarkedText) return;
            NSInteger change = board.changeCount;
            NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
            // One outline fragment cannot represent its neighboring items.
            NSString *rich = items.count == 1 ? [board stringForType:HGOutlineType] : nil;
            if (board.changeCount != change) return;
            if (rich.length && [self send:(HGEvent){.op = HGPasteRich} text:rich]) return;
            if (!rich.length && items.count == 1 && hg_query(self.handle, HGWritable)) {
                HGExternalPaste *paste = HGReadExternalPaste(items.firstObject);
                if (board.changeCount != change) return;
                if (paste.localLinks.count || paste.blockedLocalPaste) {
                    [self pasteLocalLinks:paste plainAction:HGPaste];
                    return;
                }
                text = paste.plain;
                if (paste.clip) {
                    uint64_t document = hg_query(self.handle, HGDocument);
                    if ([self send:(HGEvent){.op = HGPasteRich} text:paste.clip]) return;
                    // Code blocks and unrepresentable fragments keep the original text.
                    if (!text.length || board.changeCount != change || self.hasMarkedText ||
                        hg_query(self.handle, HGField) || hg_query(self.handle, HGDocument) != document) return;
                }
            }
            if (!text.length && [self preferPicture:board]) {
                if (![self send:(HGEvent){.op = HGPasteImage} text:nil]) NSBeep();
                return;
            }
            if (!text) text = HGOutlinePlainText(items) ?: [board stringForType:NSPasteboardTypeString];
            HGExternalPaste *guard = HGGuardPlainPaste(items, text);
            if (board.changeCount != change) return;
            if (guard) {
                [self pasteLocalLinks:guard plainAction:HGPaste];
                return;
            }
        } else {
            text = HGOutlinePlainText(board.pasteboardItems) ?: [board stringForType:NSPasteboardTypeString];
        }
        if (!text.length) return;
    }
    if (![self send:(HGEvent){.op = action} text:text]) NSBeep();
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (self.inspecting) return NO;
    HGAction op = item.tag;
    if ((item.action == @selector(performCommand:) || item.action == @selector(performEdit:) ||
         item.action == @selector(rowClipboard:) || item.action == @selector(chooseOutline:)) &&
        !documentCommandReady(self)) return NO;
    if ((item.action == @selector(performEdit:) || item.action == @selector(rowClipboard:) ||
         (item.action == @selector(performCommand:) && op == HGPasteImage)) &&
        shortcutOwnsClipboard(self.handle)) return NO;
#ifndef R6_RELEASE
    if (item.action == @selector(openFindExample:)) return dp_find_example_available() && hg_query(self.handle, HGReady) == 1;
    if (dp_find_example_active()) {
        if (item.action == @selector(chooseOutline:) || op == HGLogout) return NO;
        if (item.action == @selector(performCommand:) &&
            (op == HGImportOutline || op == HGExportOutline || op == HGSync || op == HGAttachFile || op == HGNewFile))
            return NO;
    }
#endif
    if (item.action == @selector(performCommand:) && (op == HGInspectUI || op == HGInspectPoint))
        return self.canInspect;
    if (hg_query(self.handle, HGGalleryActive) && item.action != @selector(performEdit:))
        return item.action == @selector(performCommand:) && op == HGCloseTab;
    if (item.action == @selector(performCommand:)) {
        if (op == HGToggleCompleted) {
            item.title = hg_query(self.handle, HGCompletedHidden) ? @"완료된 항목 보기" : @"완료된 항목 숨기기";
        }
        if (op == HGEditRow || op == HGNewRow || op == HGMoveBranch || op == HGCopyBranch) {
            if (!hg_query(self.handle, HGWritable) || hg_query(self.handle, HGField) != HGIdle) return NO;
        }
        if ((op == HGToggleCompleted || op == HGSelectText || op == HGOutlineMode || op == HGFocusOut)
            && hg_query(self.handle, HGField) != HGIdle) return NO;
        if (op == HGPasteImage) return [self canPastePicture:NSPasteboard.generalPasteboard];
        if (op == HGImageSettings) return hg_query(self.handle, HGPictureSelected) == 1;
        if (op == HGReloadFile && hg_query(self.handle, HGUntitledFile)) return NO;
        if (op == HGNewFile || (op == HGNewDocument && hg_query(self.handle, HGIsFileWindow))) return YES;
        if (hg_query(self.handle, HGIsFileWindow) && !allowedInFileWindow(op)) return NO;
        uint64_t option = [item.representedObject unsignedLongLongValue];
        switch (op) {
            case HGFindNext: case HGFind: case HGReplaceInDocument:
            case HGFirstSection: case HGLastSection: return hg_query(self.handle, HGDocument) != 0;
            case HGPreviousSection: case HGNextSection: case HGWholeDocument: return hg_query(self.handle, HGSectionDocument) == 1;
            case HGNewDocument: case HGImportOutline: return (hg_query(self.handle, HGMainMenuState) & HGCanCreateDocument) != 0;
            case HGNewCollection: return (hg_query(self.handle, HGMainMenuState) & HGCanCreateCollection) != 0;
            case HGLogout: return (hg_query(self.handle, HGMainMenuState) & HGAccountPresent) != 0;
            case HGToggleNavigation:
                item.title = hg_query(self.handle, HGMainMenuState) & HGSidebarVisible ? @"사이드바 가리기" : @"사이드바 보기";
                break;
            case HGSidebar:
                if (option == HGToolInbox)
                    item.title = hg_query(self.handle, HGMainMenuState) & HGInboxVisible ? @"인박스 가리기" : @"인박스 보기";
                if (option == HGToolDiscussion) {
                    item.title = hg_query(self.handle, HGMainMenuState) & HGDiscussionVisible ? @"문서 토의 가리기" : @"문서 토의 보기";
                    return hg_query(self.handle, HGDocument) != 0;
                }
                break;
            case HGToggleBranchPin:
                item.title = hg_query(self.handle, HGMainMenuState) & HGBranchPinned ?
                    @"이 가지를 즐겨찾기에서 제거" : @"이 가지를 즐겨찾기에 추가";
                return hg_query(self.handle, HGDocument) != 0 && !hg_query(self.handle, HGFilteredEmpty);
            case HGNavigateBack: case HGNavigateForward: {
                HGMenuState required = op == HGNavigateBack ? HGCanNavigateBack : HGCanNavigateForward;
                return !self.hasMarkedText && (hg_query(self.handle, HGMainMenuState) & required) != 0;
            }
            case HGNextTab: case HGPreviousTab:
                if (option == HGTabPosition) return (hg_query(self.handle, HGMainMenuState) & HGMultipleTabs) != 0;
                break;
            case HGZoomPane: case HGBalancePanes: case HGPaneChoices:
                return (hg_query(self.handle, HGMainMenuState) & HGMultiplePanes) != 0;
            case HGSetting:
                updateAppearanceState(item, self.handle, option);
                break;
            default: break;
        }
        return YES;
    }
    if (item.action != @selector(performEdit:)) return YES;
    if (hg_query(self.handle, HGExplorerScope) && (op == HGCopy || op == HGCut ||
        op == HGPaste || op == HGSelectAll)) return [self canEditExplorer:op];
    switch (op) {
        case HGUndo: return [self preparingPicture] || hg_query(self.handle, HGCanUndo) != 0;
        case HGRedo: return hg_query(self.handle, HGCanRedo) != 0;
        case HGCopy:
        case HGCut: return self.selectedRange.length != 0 || hg_query(self.handle, HGBranchMode);
        case HGPaste:
            return [NSPasteboard.generalPasteboard availableTypeFromArray:@[NSPasteboardTypeString]] != nil ||
                   [self canPastePicture:NSPasteboard.generalPasteboard] ||
                   (!hg_query(self.handle, HGField) && hg_query(self.handle, HGWritable) &&
                    HGHasFormattedText(NSPasteboard.generalPasteboard.types));
        default: return YES;
    }
}
@end
