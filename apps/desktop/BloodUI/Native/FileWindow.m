#import "InputView.h"
#import "PageWindow.h"
#import "ProfilerCounters.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

extern uint64_t dp_open_file(const void *url);
extern uint64_t dp_file_editor(uint64_t key);
extern void dp_close_file(uint64_t key);

@interface HGFileWindow : NSObject <NSWindowDelegate>
@property (nonatomic, strong) HGInputView *view;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic) uint64_t identifier;
@end

static NSMutableDictionary<NSNumber *, HGFileWindow *> *owners;

@implementation HGFileWindow
- (void)windowDidBecomeKey:(NSNotification *)notification { [_view refreshFocus]; }
- (void)windowDidResignKey:(NSNotification *)notification { [_view refreshFocus]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)notification { [_view paint]; }
- (void)windowDidMove:(NSNotification *)notification { [_view.inputContext invalidateCharacterCoordinates]; }
- (BOOL)windowShouldClose:(NSWindow *)sender { return [_view flushEdits]; }
- (void)windowWillClose:(NSNotification *)notification {
    if (hg_query(_view.handle, HGUntitledFile) && hg_query(_view.handle, HGDirty))
        [_view send:(HGEvent){.op = HGDiscardFile, .a = _identifier} text:nil];
    [_view stop];
    _window.delegate = nil;
    _window.contentView = nil;
    BOOL closed = hg_file_close(_view.handle);
    NSAssert(closed, @"An unsaved document cannot close");
    dp_close_file(_identifier);
    [owners removeObjectForKey:@(_identifier)];
}
@end

uint64_t HGFileEditorBytes(void) {
    uint64_t bytes = pageEditorBytes();
    for (HGFileWindow *owner in owners.objectEnumerator) {
        bytes = HGSumProfilerBytes(bytes, hg_editor_buffer_bytes(owner.view.sessionHandle));
    }
    return bytes;
}

BOOL flushFileWindows(void) {
    if (!flushPageWindows()) return NO;
    for (HGFileWindow *owner in owners.allValues) {
        if (![owner.view flushEdits]) return NO;
    }
    return YES;
}

void setFilesLocked(BOOL locked) {
    static BOOL wasLocked;
    if (wasLocked == locked) return;
    wasLocked = locked;
    setPageWindowsLocked(locked);
    for (HGFileWindow *owner in owners.allValues) {
        if (locked) [owner.window orderOut:nil];
        else [owner.window orderBack:nil];
    }
}

void closeFileWindows(void) {
    closePageWindows();
    for (HGFileWindow *owner in owners.allValues) [owner.window close];
}

void openOutlineFile(NSURL *url) {
#ifndef R6_RELEASE
    if (dp_find_example_active()) return;
#endif
    NSCAssert(NSThread.isMainThread, @"Open outlines on the AppKit thread");
    if ([url.pathExtension.lowercaseString isEqualToString:@"r6pages"]) {
        openPageWindow(url);
        return;
    }
    if (!owners) owners = [NSMutableDictionary new];
    uint64_t key = dp_open_file((__bridge const void *)url);
    HGFileWindow *owner = owners[@(key)];
    if (owner) { [owner.window makeKeyAndOrderFront:nil]; return; }
    uint64_t handle = key ? dp_file_editor(key) : 0;
    NSRect rect = NSMakeRect(0, 0, 850, 670);
    HGInputView *view = handle ? [[HGInputView alloc] initWithFrame:rect handle:handle] : nil;
    if (!view) {
        if (handle) hg_file_close(handle);
        if (key) dp_close_file(key);
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"개요 파일을 열지 못했습니다.";
        alert.informativeText = url.lastPathComponent ?: @"새 개요를 만들지 못했습니다.";
        [alert runModal];
        return;
    }
    owner = [HGFileWindow new];
    owner.identifier = key;
    owner.view = view;
    owners[@(key)] = owner;
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:rect styleMask:style
                                                     backing:NSBackingStoreBuffered defer:NO];
    owner.window = window;
    window.delegate = owner;
    window.releasedWhenClosed = NO;
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.opqrapp.r6.prod"])
        window.subtitle = @"전용 사본";
    window.contentMinSize = NSMakeSize(540, 360);
    window.contentView = view;
    window.initialFirstResponder = view;
    [window center];
    if (NSApp.keyWindow) [window cascadeTopLeftFromPoint:NSMakePoint(NSMinX(NSApp.keyWindow.frame),
                                                                    NSMaxY(NSApp.keyWindow.frame))];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [view start];
    [view refreshFocus];
    if (url) [NSDocumentController.sharedDocumentController noteNewRecentDocumentURL:url];
}

@implementation HGInputView (OpenOutline)
- (void)chooseOutline:(id)sender {
#ifndef R6_RELEASE
    if (dp_find_example_active()) return;
#endif
    NSOpenPanel *panel = pageOpenPanel(!hg_query(self.handle, HGIsFileWindow));
    panel.allowsMultipleSelection = YES;
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSModalResponseOK || handlePageImport(self.window, panel.URLs)) return;
        for (NSURL *url in panel.URLs) [self openWhenReady:url];
    }];
}
@end
