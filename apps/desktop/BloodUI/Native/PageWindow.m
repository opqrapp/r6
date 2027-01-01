#import "PageWindow.h"
#import "InputView.h"
#import "TextScrollHost.h"
#import "ProfilerCounters.h"
#import "R6Pages.h"

#import "StoreCodes.h"
#import "StoreArguments.h"

@interface R6PageWindow : NSWindowController <NSWindowDelegate, NSTextViewDelegate, NSMenuItemValidation>
@property(nonatomic, strong) R6Pages *pages;
@property(nonatomic, strong) NSTextView *text;
@property(nonatomic, strong) NSTextField *jump;
@property(nonatomic, strong) NSStackView *bar;
@property(nonatomic, strong) NSButton *previous;
@property(nonatomic, strong) NSButton *next;
@property(nonatomic, strong) NSURL *destination;
- (BOOL)flush:(BOOL)closing;
@end

static NSMutableDictionary<NSURL *, R6PageWindow *> *windows;
static BOOL locked;

UTType *pageFileType(void) {
    return [UTType typeWithFilenameExtension:@"r6pages"];
}

BOOL checkPagePath(NSURL *url, BOOL textSource) {
    if (locked) return NO;
    NSData *path = [url.path dataUsingEncoding:NSUTF8StringEncoding];
    HGPathKind kind = textSource ? HGPathText : HGPathPages;
    if (url.isFileURL && path.length && dp_service(HGStoreCheckPath, kind, 0, path.bytes, path.length)) return YES;
    NSAlert *alert = [NSAlert new];
    alert.messageText = textSource ? @"독립된 .txt 파일을 선택하세요." : @"독립된 .r6pages 파일을 선택하세요.";
    alert.informativeText = @"다른 버전의 전용 폴더와 파일 링크는 사용할 수 없습니다.";
    [alert runModal];
    return NO;
}

static BOOL transferring(NSURL *url) {
    for (R6PageWindow *owner in windows.allValues) {
        if ([owner.destination isEqual:url]) return YES;
    }
    return NO;
}

uint64_t pageEditorBytes(void) {
    uint64_t bytes = 0;
    for (R6PageWindow *owner in windows.objectEnumerator) {
        // Use the UTF-16 length of the currently loaded page without encoding it.
        NSUInteger count = owner.text.textStorage.length;
        if (count > UINT64_MAX / sizeof(unichar)) return UINT64_MAX;
        bytes = HGSumProfilerBytes(bytes, count * sizeof(unichar));
    }
    return bytes;
}

BOOL flushPageWindows(void) {
    if (pageImportActive()) { NSBeep(); return NO; }
    for (R6PageWindow *owner in windows.allValues) {
        if (![owner flush:NO]) return NO;
    }
    return YES;
}

void closePageWindows(void) {
    for (R6PageWindow *owner in windows.allValues) [owner.window close];
}

void setPageWindowsLocked(BOOL value) {
    locked = value;
    for (R6PageWindow *owner in windows.allValues) {
        if (value) [owner.window orderOut:nil];
        else [owner.window orderBack:nil];
    }
}

@implementation R6PageWindow

- (void)updateRange {
    NSString *range = [NSString stringWithFormat:@"%llu–%llu행 · 전체 %llu행",
                       _pages.first, _pages.first + _pages.count - 1, _pages.total];
    self.window.subtitle = range;
    _previous.enabled = _pages.first > 1;
    _next.enabled = _pages.count <= _pages.total - _pages.first;
}

- (void)displayRow:(uint64_t)row {
    NSAssert(row >= _pages.first && row - _pages.first < _pages.count, @"Jump must be inside the loaded page");
    _text.string = _pages.text;
    [_text.undoManager removeAllActions];
    NSUInteger offset = 0;
    for (uint64_t i = _pages.first; i < row; i++) {
        NSRange range = [_text.string rangeOfString:@"\n" options:NSLiteralSearch
                                            range:NSMakeRange(offset, _text.string.length - offset)];
        if (range.location == NSNotFound) break;
        offset = NSMaxRange(range);
    }
    _text.selectedRange = NSMakeRange(offset, 0);
    [_text scrollRangeToVisible:_text.selectedRange];
    _jump.stringValue = @"";
    self.window.documentEdited = NO;
    [self updateRange];
    [self.window makeFirstResponder:_text];
}

// Stop large pastes before they expand the text storage or undo stack.
// Ordinary keystrokes do not encode or scan the page. The store performs
// the exact UTF-8 size and character validation at save time.
- (BOOL)textView:(NSTextView *)view shouldChangeTextInRange:(NSRange)range
        replacementString:(NSString *)replacement {
    if (_destination) return NO;
    if (!replacement.length) return YES;
    const NSUInteger limit = 4 << 20;
    NSUInteger old = view.string.length;
    if (range.location > old || range.length > old - range.location) return NO;
    if (replacement.length > limit || old - range.length > limit - replacement.length) {
        self.window.subtitle = @"한 구간에는 최대 4 MiB의 텍스트를 입력할 수 있습니다.";
        NSBeep();
        return NO;
    }
    if (![replacement containsString:@"\n"]) return YES;
    NSUInteger rows = 1;
    for (NSUInteger i = 0; i < 2; i++) {
        NSString *part = i ? view.string : replacement;
        NSUInteger offset = 0;
        while (offset < part.length) {
            NSRange rest = NSMakeRange(offset, part.length - offset);
            NSUInteger next = [part rangeOfString:@"\n" options:NSLiteralSearch range:rest].location;
            if (next == NSNotFound) break;
            if (!i || !NSLocationInRange(next, range)) rows++;
            if (rows > 4096) {
                self.window.subtitle = @"한 구간에는 최대 4,096행을 입력할 수 있습니다.";
                NSBeep();
                return NO;
            }
            offset = next + 1;
        }
    }
    return YES;
}

- (void)textDidChange:(NSNotification *)notification {
    self.window.documentEdited = YES;
}

- (BOOL)flush:(BOOL)closing {
    if (_destination || self.window.attachedSheet || _text.hasMarkedText) { NSBeep(); return NO; }
    if (!self.window.documentEdited) return YES;
    NSError *error = nil;
    if ([_pages saveText:_text.string error:&error]) {
        self.window.documentEdited = NO;
        [self updateRange];
        return YES;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"이 구간의 변경 사항을 저장하지 못했습니다.";
    alert.informativeText = error.localizedDescription ?: @"다른 곳에 편집 내용을 복사한 뒤 다시 시도하세요.";
    [alert addButtonWithTitle:@"계속 편집"];
    if (closing) [alert addButtonWithTitle:@"변경 사항 버리고 닫기"].hasDestructiveAction = YES;
    return [alert runModal] == NSAlertSecondButtonReturn && closing;
}

- (BOOL)windowShouldClose:(NSWindow *)sender { return [self flush:YES]; }

- (void)windowWillClose:(NSNotification *)notification {
    [self.pages close];
    [windows removeObjectForKey:self.window.representedURL];
}

- (void)savePage:(id)sender { [self flush:NO]; }

- (void)movePage:(id)sender {
    if (![self flush:NO]) return;
    uint64_t row;
    if (sender == _previous) {
        if (_pages.first <= 1) return;
        row = _pages.first - 1;
    } else if (sender == _next) {
        if (_pages.count > _pages.total - _pages.first) return;
        row = _pages.first + _pages.count;
    } else {
        NSScanner *scanner = [NSScanner scannerWithString:_jump.stringValue];
        unsigned long long n;
        if (![scanner scanUnsignedLongLong:&n] || !scanner.isAtEnd || n < 1 || n > _pages.total) {
            NSBeep();
            [_jump selectText:nil];
            return;
        }
        row = n;
    }
    NSError *error = nil;
    if (![_pages loadRow:row error:&error]) {
        [self presentError:error];
        return;
    }
    [self displayRow:row];
}

- (void)transfer:(NSURL *)url copy:(BOOL)copy {
    if (!checkPagePath(url, NO) || _destination) return;
    if (windows[url] || transferring(url)) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"열려 있거나 동기화 중인 파일입니다.";
        alert.informativeText = @"다른 사본을 선택하거나 해당 창을 닫은 뒤 다시 시도하세요.";
        [alert runModal];
        return;
    }
    _destination = url;
    _text.editable = NO;
    for (NSControl *control in _bar.arrangedSubviews) control.enabled = NO;
    self.window.subtitle = copy ? @"동기화 사본 만드는 중…" : @"변경 사항 동기화 중…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = nil;
        BOOL ok = copy ? [self.pages copyToURL:url error:&error] : [self.pages syncWithURL:url error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.destination = nil;
            self.text.editable = YES;
            for (NSControl *control in self.bar.arrangedSubviews) control.enabled = YES;
            if (ok && !copy) [self displayRow:self.pages.first];
            else [self updateRange];
            if (!ok && locked) self.window.subtitle = error.localizedDescription;
            else if (!ok) [self presentError:error];
        });
    });
}

- (void)copyPageFile:(id)sender {
    if (![self flush:NO]) return;
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[pageFileType()];
    panel.nameFieldStringValue = [self.window.representedURL.lastPathComponent.stringByDeletingPathExtension
                                    stringByAppendingString:@" 사본.r6pages"];
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) [self transfer:panel.URL.URLByStandardizingPath copy:YES];
    }];
}

- (void)syncPageFile:(id)sender {
    if (![self flush:NO]) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[pageFileType()];
    panel.resolvesAliases = NO;
    panel.prompt = @"양쪽 파일 동기화";
    panel.message = @"같은 문서의 사본을 선택하세요. 두 파일에 서로의 변경 사항을 반영합니다.";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response == NSModalResponseOK) [self transfer:panel.URL.URLByStandardizingPath copy:NO];
    }];
}

- (void)chooseOutline:(id)sender {
    NSOpenPanel *panel = pageOpenPanel(NO);
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || locked || handlePageImport(self.window, panel.URLs)) return;
        openOutlineFile(panel.URL);
    }];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (_destination || locked) return NO;
    if (item.action == @selector(performCommand:)) return item.tag == HGCloseTab || item.tag == HGSave;
    if (item.action != @selector(performEdit:)) return YES;
    NSTextView *editor = (NSTextView *)self.window.firstResponder;
    if (![editor isKindOfClass:NSTextView.class]) return NO;
    switch (item.tag) {
        case HGUndo: return editor.undoManager.canUndo;
        case HGRedo: return editor.undoManager.canRedo;
        case HGCut: case HGCopy: return editor.selectedRange.length > 0;
        case HGPaste: case HGSelectAll: return YES;
        default: return NO;
    }
}

- (void)performCommand:(NSMenuItem *)sender {
    if (sender.tag == HGCloseTab) [self.window performClose:nil];
    if (sender.tag == HGSave) [self savePage:sender];
}

- (void)performEdit:(NSMenuItem *)sender {
    if (![self validateMenuItem:sender]) return;
    NSTextView *editor = (NSTextView *)self.window.firstResponder;
    switch (sender.tag) {
        case HGUndo: [editor.undoManager undo]; break;
        case HGRedo: [editor.undoManager redo]; break;
        case HGCut: [editor cut:sender]; break;
        case HGCopy: [editor copy:sender]; break;
        case HGPaste: [editor pasteAsPlainText:sender]; break;
        case HGSelectAll: [editor selectAll:sender]; break;
    }
}

- (void)prepareEditor {
    NSWindow *window = self.window;
    _previous = [NSButton buttonWithTitle:@"이전 구간" target:self action:@selector(movePage:)];
    _next = [NSButton buttonWithTitle:@"다음 구간" target:self action:@selector(movePage:)];
    _jump = [NSTextField textFieldWithString:@""];
    _jump.placeholderString = @"행 번호";
    _jump.accessibilityLabel = @"이동할 행 번호";
    _jump.target = self;
    _jump.action = @selector(movePage:);
    [_jump.widthAnchor constraintEqualToConstant:120].active = YES;
    _bar = [NSStackView stackViewWithViews:@[
        _previous, _next, _jump,
        [NSButton buttonWithTitle:@"이동" target:self action:@selector(movePage:)],
        [NSButton buttonWithTitle:@"저장" target:self action:@selector(savePage:)],
        [NSButton buttonWithTitle:@"동기화 사본 만들기…" target:self action:@selector(copyPageFile:)],
        [NSButton buttonWithTitle:@"사본과 동기화…" target:self action:@selector(syncPageFile:)]
    ]];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    HGInstallTextScrollHost(scroll);
    _text = (NSTextView *)scroll.documentView;
    _text.richText = NO;
    _text.importsGraphics = NO;
    _text.allowsUndo = YES;
    _text.font = [NSFont systemFontOfSize:18];
    _text.textContainerInset = NSMakeSize(18, 14);
    _text.delegate = self;
    _text.accessibilityLabel = @"현재 구간의 본문";
    _text.automaticQuoteSubstitutionEnabled = NO;
    _text.automaticDashSubstitutionEnabled = NO;
    _text.automaticTextReplacementEnabled = NO;
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *body = window.contentView;
    [body addSubview:_bar];
    [body addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [_bar.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:12],
        [_bar.topAnchor constraintEqualToAnchor:body.topAnchor constant:10],
        [scroll.topAnchor constraintEqualToAnchor:_bar.bottomAnchor constant:10],
        [scroll.leadingAnchor constraintEqualToAnchor:body.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:body.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:body.bottomAnchor]
    ]];
    window.contentMinSize = NSMakeSize(_bar.fittingSize.width + 24, 300);
    _text.undoManager.levelsOfUndo = 32;
    window.initialFirstResponder = _text;
    [self displayRow:1];
}
@end

void openPageWindow(NSURL *url) {
    NSCAssert(NSThread.isMainThread, @"Route files through the AppKit thread");
    url = url.URLByStandardizingPath;
    if (!checkPagePath(url, NO)) return;
    if (windows[url]) { [windows[url].window makeKeyAndOrderFront:nil]; return; }
    if (transferring(url)) { NSBeep(); return; }
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.opqrapp.r6.prod"]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"대용량 문서를 직접 편집하시겠습니까?";
        alert.informativeText = @"이 개발 앱은 선택한 파일에 변경 사항을 저장합니다. 원본을 보존하려면 별도 사본을 여세요.";
        [alert addButtonWithTitle:@"취소"];
        [alert addButtonWithTitle:@"직접 편집"];
        if ([alert runModal] != NSAlertSecondButtonReturn || locked) return;
    }
    NSError *error = nil;
    R6Pages *pages = [[R6Pages alloc] initWithURL:url error:&error];
    if (!pages) { [NSApp presentError:error]; return; }
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 880, 680)
        styleMask:style backing:NSBackingStoreBuffered defer:NO];
    R6PageWindow *owner = [[R6PageWindow alloc] initWithWindow:window];
    owner.pages = pages;
    if (!windows) windows = [NSMutableDictionary new];
    windows[url] = owner;
    window.delegate = owner;
    window.restorable = NO;
    window.releasedWhenClosed = NO;
    window.title = HGDocumentWindowTitle(url.lastPathComponent);
    window.representedURL = url;
    [owner prepareEditor];
    [window center];
    [owner showWindow:nil];
    [NSDocumentController.sharedDocumentController noteNewRecentDocumentURL:url];
}
