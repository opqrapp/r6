#import "SessionSheets.h"
#import "LocalLinksStore.h"
#import "InputView.h"
#import <objc/runtime.h>

// Keep the entire path inspectable even when it exceeds the width of a sheet.
static NSScrollView *textPreview(NSAttributedString *text, CGFloat width, CGFloat maxHeight) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, maxHeight)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    NSTextView *body = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    body.editable = NO;
    body.drawsBackground = NO;
    body.automaticLinkDetectionEnabled = NO;
    body.automaticDataDetectionEnabled = NO;
    body.verticallyResizable = YES;
    NSRange range = NSMakeRange(0, text.length);
    [body.textStorage setAttributedString:text];
    [body.textStorage addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:14] range:range];
    [body.textStorage removeAttribute:NSLinkAttributeName range:range];
    body.textContainer.widthTracksTextView = YES;
    body.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = body;
    [body.layoutManager ensureLayoutForTextContainer:body.textContainer];
    CGFloat height = NSHeight([body.layoutManager usedRectForTextContainer:body.textContainer]);
    CGFloat contentHeight = ceil(height) + 8;
    [scroll setFrameSize:NSMakeSize(width, MIN(maxHeight, contentHeight))];
    [body setFrameSize:NSMakeSize(scroll.contentSize.width, contentHeight)];
    return scroll;
}

static void reportFailure(NSWindow *window, NSString *message) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    [alert addButtonWithTitle:@"확인"];
    [alert beginSheetModalForWindow:window completionHandler:nil];
}

static void reconnect(HGInputView *view, NSString *href, NSURL *previous) {
    NSWindow *window = view.window;
    NSOpenPanel *picker = NSOpenPanel.openPanel;
    picker.message = @"이 Mac에서만 연결할 대상을 선택하세요.";
    picker.prompt = @"다시 연결";
    picker.canChooseDirectories = YES;
    picker.canChooseFiles = YES;
    HGPresentSessionSheet(view, picker, ^(NSModalResponse response) {
        if (response == NSModalResponseOK && !HGReconnectLocalLink(href, previous, picker.URL))
            reportFailure(window, @"연결을 저장하지 못했습니다. 기존 연결은 유지됩니다.");
    });
}

static void missingLink(HGInputView *view, NSString *href, NSURL *url) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = url ? @"연결한 대상을 찾을 수 없습니다." : @"이 Mac에 연결되지 않은 링크입니다.";
    if (url) alert.accessoryView = textPreview([[NSAttributedString alloc] initWithString:url.path], 400, 160);
    [alert addButtonWithTitle:@"취소"].keyEquivalent = @"\e";
    [alert addButtonWithTitle:@"다시 연결…"];
    if (url) [alert addButtonWithTitle:@"경로 복사"];
    HGPresentSessionSheet(view, alert, ^(NSModalResponse response) {
        if (response == NSAlertSecondButtonReturn) reconnect(view, href, url);
        if (url && response == NSAlertThirdButtonReturn) {
            NSPasteboard *board = NSPasteboard.generalPasteboard;
            [board clearContents];
            if (![board setString:url.path forType:NSPasteboardTypeString]) NSBeep();
        }
    });
}

static NSDictionary *targetInfo(NSURL *url) {
    NSArray *keys = @[NSURLFileResourceIdentifierKey, NSURLIsApplicationKey, NSURLIsAliasFileKey,
                      NSURLIsRegularFileKey, NSURLIsDirectoryKey];
    NSDictionary *values = [url resourceValuesForKeys:keys error:nil];
    if (![values[NSURLIsRegularFileKey] boolValue] && ![values[NSURLIsDirectoryKey] boolValue]) return nil;
    return values;
}

static NSString *openTitle(NSURL *url, NSDictionary *info) {
    if ([info[NSURLIsAliasFileKey] boolValue]) return nil;
    if ([info[NSURLIsApplicationKey] boolValue]) return @"앱 실행";
    if ([info[NSURLIsDirectoryKey] boolValue]) return @"폴더 열기";
    if ([@[@"htm", @"html"] containsObject:url.pathExtension.lowercaseString]) return @"HTML 열기";
    return @"파일 열기";
}

void HGOpenLocalLink(HGInputView *view, NSString *href) {
    NSWindow *window = view.window;
    if (!window || window.attachedSheet || hg_query(view.sessionHandle, HGReady) != 1) return;
    NSURL *stored = nil;
    if (!HGReadLocalLink(href, &stored)) {
        reportFailure(window, @"이 Mac의 링크 정보를 읽지 못했습니다.");
        return;
    }
    NSURL *target = stored.URLByResolvingSymlinksInPath;
    NSDictionary *info = targetInfo(target);
    if (!info) {
        missingLink(view, href, stored);
        return;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"이 Mac에서 열 대상을 확인하세요.";
    alert.accessoryView = textPreview([[NSAttributedString alloc] initWithString:target.path], 400, 160);
    [alert addButtonWithTitle:@"취소"].keyEquivalent = @"\e";
    [alert addButtonWithTitle:@"Finder에서 보기"];
    NSString *title = openTitle(target, info);
    if (title) [alert addButtonWithTitle:title];
    HGPresentSessionSheet(view, alert, ^(NSModalResponse response) {
        BOOL reveal = response == NSAlertSecondButtonReturn;
        if (!reveal && !(title && response == NSAlertThirdButtonReturn)) return;
        // A link, symlink or bundle may have changed while the sheet was open.
        NSURL *current = nil;
        if (!HGReadLocalLink(href, &current) || ![current isEqual:stored] ||
            ![current.URLByResolvingSymlinksInPath isEqual:target] ||
            ![targetInfo(current.URLByResolvingSymlinksInPath) isEqual:info]) {
            reportFailure(window, @"대상이 변경되었습니다. 링크를 다시 확인하세요.");
            return;
        }
        if (reveal) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[target]];
        else if (![NSWorkspace.sharedWorkspace openURL:target])
            reportFailure(window, @"대상을 열 수 없습니다.");
    });
}

static char previewKey;

@interface HGLocalPreview : NSViewController <NSPopoverDelegate>
@property(nonatomic, weak) HGInputView *editor;
@property(nonatomic, weak) NSPopover *popover;
@property(nonatomic, strong) NSUUID *registration;
@property(nonatomic, copy) void (^confirm)(BOOL);
@property(nonatomic, strong) NSButton *apply;
@end

@implementation HGLocalPreview
- (void)closeWithChoice:(NSButton *)sender {
    HGInputView *editor = self.editor;
    if (!HGFinishPresentation(editor.sessionHandle, self.registration)) return;
    NSWindow *window = editor.window;
    void (^confirm)(BOOL) = self.confirm;
    BOOL useLinks = sender == self.apply;
    [self.popover close];
    if (!confirm || !window.visible || window.attachedSheet || hg_query(editor.sessionHandle, HGReady) != 1) return;
    [window makeKeyWindow];
    if ([window makeFirstResponder:editor] && window.firstResponder == editor && sender)
        confirm(useLinks);
}

- (void)cancelOperation:(id)sender {
    (void)sender;
    [self closeWithChoice:nil];
}

- (void)popoverDidClose:(NSNotification *)notification {
    HGInputView *editor = self.editor;
    HGFinishPresentation(editor.sessionHandle, self.registration);
    self.confirm = nil;
    if (editor && objc_getAssociatedObject(editor, &previewKey) == notification.object)
        objc_setAssociatedObject(editor, &previewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end

void HGPreviewLocalPaste(HGInputView *view, NSAttributedString *rendered, void (^confirm)(BOOL useLinks)) {
    if (!view.window || view.window.attachedSheet || view.hasMarkedText || hg_query(view.sessionHandle, HGReady) != 1) return;
    NSPopover *previous = objc_getAssociatedObject(view, &previewKey);
    [previous close];
    NSRect screen = [view firstRectForCharacterRange:view.selectedRange actualRange:NULL];
    NSRect anchor = [view convertRect:[view.window convertRectFromScreen:screen] fromView:nil];
    anchor.size.width = MAX(1, anchor.size.width);
    anchor = NSIntersectionRect(anchor, view.visibleRect);
    if (NSIsEmptyRect(anchor)) anchor = NSMakeRect(NSMidX(view.visibleRect), NSMidY(view.visibleRect), 1, 1);

    HGLocalPreview *preview = [HGLocalPreview new];
    preview.editor = view;
    preview.confirm = confirm;
    NSButton *cancel = [NSButton buttonWithTitle:@"취소" target:preview action:@selector(cancelOperation:)];
    cancel.keyEquivalent = @"\e";
    NSButton *original = [NSButton buttonWithTitle:@"원문 그대로" target:preview action:@selector(closeWithChoice:)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[cancel, original]];
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    NSTextField *title = [NSTextField labelWithString:rendered.length ? @"로컬 링크 미리보기" : @"로컬 링크를 변환할 수 없습니다."];
    title.font = [NSFont boldSystemFontOfSize:13];
    NSTextField *notice = [NSTextField labelWithString:@"원문을 붙이면 글에 적힌 경로도 문서에 저장됩니다."];
    notice.textColor = NSColor.secondaryLabelColor;
    NSStackView *stack = [NSStackView stackViewWithViews:@[title, notice, buttons]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    if (rendered.length) {
        preview.apply = [NSButton buttonWithTitle:@"링크로 붙이기" target:preview action:@selector(closeWithChoice:)];
        preview.apply.keyEquivalent = @"\r";
        [buttons addArrangedSubview:preview.apply];
        NSScrollView *body = textPreview(rendered, 400, 144);
        [body.widthAnchor constraintEqualToConstant:400].active = YES;
        [body.heightAnchor constraintEqualToConstant:NSHeight(body.frame)].active = YES;
        [stack insertArrangedSubview:body atIndex:1];
    }
    stack.edgeInsets = NSEdgeInsetsMake(14, 16, 14, 16);
    preview.view = stack;
    NSPopover *popover = [NSPopover new];
    popover.behavior = NSPopoverBehaviorTransient;
    popover.animates = NO;
    popover.contentViewController = preview;
    popover.contentSize = stack.fittingSize;
    popover.delegate = preview;
    preview.popover = popover;
    preview.registration = HGTrackPresentation(view.sessionHandle, ^{
        preview.confirm = nil;
        [popover close];
    });
    objc_setAssociatedObject(view, &previewKey, popover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [popover showRelativeToRect:anchor ofView:view preferredEdge:NSMaxYEdge];
    [stack.window makeKeyWindow];
    [stack.window makeFirstResponder:preview.apply ?: cancel];
}
