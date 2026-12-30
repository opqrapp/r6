#import "InputView.h"

// Only window lifetime and native event delivery live here. The gallery owns
// an isolated Blood handle with no database, sync worker or autosave timer.
@interface HGComponentWindow : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) HGInputView *view;
@end

static HGComponentWindow *gallery;

@implementation HGComponentWindow
- (void)windowDidBecomeKey:(NSNotification *)note { [_view refreshFocus]; }
- (void)windowDidResignKey:(NSNotification *)note { [_view refreshFocus]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)note { [_view paint]; }
- (void)windowDidMove:(NSNotification *)note { [_view.inputContext invalidateCharacterCoordinates]; }

- (void)windowWillClose:(NSNotification *)note {
    _window.delegate = nil;
    [_view stop];
    _window.contentView = nil;
    uint64_t handle = _view.sessionHandle;
    if (!hg_gallery_close(handle)) NSLog(@"Could not release component gallery");
    gallery = nil;
}
@end

void showComponentGallery(void) {
    NSCAssert(NSThread.isMainThread, @"Component gallery must run on the main thread");
    if (gallery) { [gallery.window makeKeyAndOrderFront:nil]; return; }
    NSRect frame = NSMakeRect(0, 0, 884, 638);
    uint64_t handle = hg_gallery_open();
    HGInputView *view = handle ? [[HGInputView alloc] initWithFrame:frame handle:handle] : nil;
    if (!view) {
        if (handle) hg_gallery_close(handle);
        NSBeep();
        return;
    }
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:style
                                                    backing:NSBackingStoreBuffered defer:NO];
    gallery = [HGComponentWindow new];
    gallery.view = view;
    gallery.window = window;
    window.title = @"UI 컴포넌트 둘러보기";
    window.delegate = gallery;
    window.releasedWhenClosed = NO;
    window.contentMinSize = NSMakeSize(786, 584);
    window.acceptsMouseMovedEvents = YES;
    view.accessibilityLabel = @"컴포넌트 입력 예시";
    installWorkspaceChrome(window, view);
    [view connectKeys];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [view send:(HGEvent){.op = HGResize, .x = view.bounds.size.width, .y = view.bounds.size.height} text:nil];
    [view refreshFocus];
}
