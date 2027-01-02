#import "InputView.h"
#import "Profiler.h"

#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
extern int dp_demo_prepare(void);
extern void dp_demo_present(void *window, uint64_t handle);
#endif

#if defined(R6_RELEASE) || defined(R6_DEV_UPDATE_PREVIEW)
extern void dp_updates_start(uint64_t handle);
extern void dp_updates_stop(void);
#endif

#ifdef R6_RELEASE
extern bool canSwitchUpdateServer(void);
extern bool dp_choose_server(uint64_t selection);
static uint64_t requestedServer;
void requestServerRestart(uint64_t selection) {
    dispatch_async(dispatch_get_main_queue(), ^{
        requestedServer = selection;
        [NSApp terminate:nil];
        requestedServer = 0;
    });
}
#elif defined(R6_DEV_UPDATE_PREVIEW)
#import "DevUpdateRestart.h"
extern bool canRestartPreview(void);
extern void previewRestartFailed(NSString *reason);
static BOOL requestingPreviewRestart;
static NSPipe *previewExitGate;

void requestPreviewRestart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (requestingPreviewRestart || previewExitGate) return;
        requestingPreviewRestart = YES;
        [NSApp terminate:nil];
        if (requestingPreviewRestart && !previewExitGate)
            previewRestartFailed(@"저장 상태를 확인한 뒤 다시 시작하세요.");
        requestingPreviewRestart = NO;
    });
}
#endif

// A quit request from another process can arrive while AppKit is waiting
// for its next event. Wake the loop so stop: returns through hg_main.
static void stopApplicationLoop(NSApplication *app) {
    [app stop:nil];
    NSEvent *wake = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0
        context:nil subtype:0 data1:0 data2:0];
    [app postEvent:wake atStart:YES];
}

@interface HGApplication : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic) NSSize minimum;
@property (nonatomic, strong) HGInputView *view;
@end

@implementation HGApplication
// This app owns its workspace window. NSDocumentController must not
// attempt to synthesize an untitled .r6 file before startup has finished.
- (BOOL)applicationOpenUntitledFile:(NSApplication *)sender {
    if (_window) [_window makeKeyAndOrderFront:nil];
    return YES;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSApp.mainMenu = desktopMenu();
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                              NSWindowStyleMaskFullSizeContentView;
    _window = [[NSWindow alloc] initWithContentRect:_view.frame styleMask:style
                                           backing:NSBackingStoreBuffered defer:NO];
    _window.title = HGDocumentWindowTitle(nil);
    _window.delegate = self;
    _window.releasedWhenClosed = NO;
    _window.contentMinSize = _minimum;
    installWorkspaceChrome(_window, _view);
#ifndef R6_RELEASE
    if (dp_find_example_active()) { _window.restorable = NO; [_window center]; }
    else
#endif
    {
        if (![_window setFrameUsingName:@"PadoPado.Blood.Workspace"]) [_window center];
        [_window setFrameAutosaveName:@"PadoPado.Blood.Workspace"];
    }
    [_window makeKeyAndOrderFront:nil];
    [_window makeFirstResponder:_view];
    [NSApp activate];
    [_view refreshFocus];
    registerWorkspace(_view);
    [_view start];
#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
    dp_demo_present((__bridge void *)_window, _view.handle);
#endif
#ifndef R6_RELEASE
    if (dp_find_example_active() && ![_view send:(HGEvent){.op = HGFindExample} text:nil]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"검색 예시를 열지 못했습니다.";
        alert.informativeText = [_view textForKey:HGTextMessage] ?: @"전용 폴더를 확인하세요.";
        [alert runModal];
        [NSApp terminate:nil];
    }
#endif
#if defined(R6_RELEASE) || defined(R6_DEV_UPDATE_PREVIEW)
    dp_updates_start(_view.handle);
#endif
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == _window && _view.sessionHandle)
        hg_navigation_primary_closed(_view.sessionHandle);
}

- (void)windowDidBecomeKey:(NSNotification *)notification { [_view refreshFocus]; }
- (void)windowDidResignKey:(NSNotification *)notification { [_view refreshFocus]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)notification {
    [_view updateLiveVisibility];
    [_view paint];
}
- (void)windowDidDeminiaturize:(NSNotification *)notification { [_view paint]; }
- (void)windowDidMove:(NSNotification *)notification { [_view.inputContext invalidateCharacterCoordinates]; }
- (BOOL)windowShouldClose:(NSWindow *)sender {
    if (hg_query(_view.handle, HGLoginWaiting)) {
        [_view send:(HGEvent){.op = HGCancel} text:nil];
        return NO;
    }
    return [_view flushEdits];
}

- (void)application:(NSApplication *)sender openURLs:(NSArray<NSURL *> *)urls {
#ifndef R6_RELEASE
    if (dp_find_example_active()) return;
#endif
    for (NSURL *url in urls) {
        if (url.isFileURL && ([url.pathExtension.lowercaseString isEqualToString:@"r6"] ||
                              [url.pathExtension.lowercaseString isEqualToString:@"r6pages"])) {
            [_view openWhenReady:url];
        } else if (url.isFileURL && [url.pathExtension.lowercaseString isEqualToString:@"r6workspace"]) {
            [_view openWhenReady:url];
        } else if (!url.isFileURL && url.absoluteString.length <= 256) {
            [_view openWhenReady:url];
        }
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    [_window makeKeyAndOrderFront:nil];
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }

// Each window saves only its own organization's documents, so a window's
// flush may pass over text another layout holds. Once every window has
// saved, text still unsaved, a composition or a write in flight refuses
// quitting like logout does. The window that shows the text comes forward;
// text no window shows may only be dropped by an explicit choice.
- (BOOL)keepsUnsavedEdits {
    uint64_t session = _view.sessionHandle;
    HGQuitState blocker = session ? hg_query(session, HGQuitBlocker) : HGQuitReady;
    if (blocker != HGQuitSaving && blocker != HGQuitUnsaved) return NO;
    uint64_t owner = hg_query(session, HGUnsavedWindow);
    // Only text no real window holds may be dropped; a window that AppKit
    // fails to find still owns its text, so quitting stops instead.
    BOOL discardable = blocker == HGQuitUnsaved && owner == UINT64_MAX;
    BOOL shown = NO;
    for (NSWindow *window in NSApp.windows) {
        if (owner == UINT64_MAX) break;
        if (![window.initialFirstResponder isKindOfClass:HGInputView.class]) continue;
        HGInputView *candidate = (HGInputView *)window.initialFirstResponder;
        if (candidate.sessionHandle != session || candidate.workspaceID != owner) continue;
        [window makeKeyAndOrderFront:nil];
        shown = YES;
        break;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"저장하지 않은 변경이 남아 있어 종료하지 않았습니다.";
    if (blocker == HGQuitSaving) alert.informativeText = @"변경을 저장하는 중입니다. 잠시 후 다시 종료하세요.";
    else if (shown) alert.informativeText = @"이 창에서 입력 중인 글자를 확정하거나, 저장할 수 없는 문서를 사본으로 내보내거나 변경을 버린 뒤 다시 종료하세요.";
    else if (!discardable) alert.informativeText = @"변경이 있는 창을 앞으로 가져오지 못했습니다. 윈도우 메뉴에서 그 창을 찾아 변경을 처리한 뒤 다시 종료하세요.";
    else alert.informativeText = @"열린 창에 표시되지 않은 변경입니다. 다른 조직에 남겨 둔 배치라면 그 조직으로 돌아가 처리하세요. 버린 변경은 되돌릴 수 없습니다.";
    [alert addButtonWithTitle:@"계속 편집"];
    if (discardable) [alert addButtonWithTitle:@"변경을 버리고 종료"].hasDestructiveAction = YES;
    NSModalResponse reply = [alert runModal];
    return !(discardable && reply == NSAlertSecondButtonReturn);
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    // Return through hg_main so Blood releases the editor before process exit.
    if (!flushWorkspaceWindows() || !flushFileWindows() || ![_view flushEdits]) return NSTerminateCancel;
    if ([self keepsUnsavedEdits]) return NSTerminateCancel;
#ifdef R6_RELEASE
    if (requestedServer && (!canSwitchUpdateServer() || !dp_choose_server(requestedServer))) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"서버를 변경할 수 없습니다.";
        alert.informativeText = @"계정 및 업데이트 상태를 확인하고 다시 시도하세요.";
        [alert runModal];
        return NSTerminateCancel;
    }
#elif defined(R6_DEV_UPDATE_PREVIEW)
    if (requestingPreviewRestart) {
        // Recheck after any save sheets. Leave all editors intact on failure.
        NSPipe *gate = [NSPipe pipe];
        if (!canRestartPreview() || !HGLaunchNextDev(gate)) {
            requestingPreviewRestart = NO;
            previewRestartFailed(@"개발 앱을 다시 시작할 수 없습니다. 다시 시도하세요.");
            return NSTerminateCancel;
        }
        previewExitGate = gate;
    }
#endif
    closeFileWindows();
    [_view stop];
    closeWorkspaceWindows();
#ifdef R6_RELEASE
    if (requestedServer) {
        NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
        configuration.createsNewApplicationInstance = YES;
        [NSWorkspace.sharedWorkspace openApplicationAtURL:NSBundle.mainBundle.bundleURL configuration:configuration
            completionHandler:^(NSRunningApplication *next, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!next && error) [sender presentError:error];
                    stopApplicationLoop(sender);
                });
            }];
        return NSTerminateCancel;
    }
#endif
    stopApplicationLoop(sender);
    return NSTerminateCancel;
}
@end

#ifndef R6_NATIVE_CHECKS
uint64_t hg_os_run(uint64_t handle, double width, double height, double minW, double minH) {
    NSCAssert(NSThread.isMainThread && handle != 0, @"AppKit needs a live editor on the main thread");
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];
    HGApplication *delegate = [HGApplication new];
    delegate.minimum = NSMakeSize(minW, minH);
    delegate.view = [[HGInputView alloc] initWithFrame:NSMakeRect(0, 0, width, height) handle:handle];
    if (!delegate.view) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Metal 편집기를 초기화할 수 없습니다.";
        [alert runModal];
        return EXIT_FAILURE;
    }
    app.delegate = delegate;
    HGStartProfiler();
    NSTimer *live = HGStartLivePerformance(delegate.view);
    [app run];
    [live invalidate];
    HGStopProfiler();
#if defined(R6_RELEASE) || defined(R6_DEV_UPDATE_PREVIEW)
    dp_updates_stop();
#endif
    app.delegate = nil;
    delegate.window.delegate = nil;
    delegate.window.contentView = nil;
    return EXIT_SUCCESS;
}

int main(void) {
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        NSString *identifier = bundle.bundleIdentifier;
        BOOL production = [identifier isEqualToString:@"com.opqrapp.r6.prod"];
#ifdef R6_RELEASE
        if (!production || [bundle objectForInfoDictionaryKey:@"R6StagedBuild"]) {
            fputs("배포 준비 중인 앱입니다. GitHub Releases에서 설치하세요.\n", stderr);
            return EXIT_FAILURE;
        }
#else
        if (!identifier || production || [identifier isEqualToString:@"com.opqrapp.r6.beta"]) return EXIT_FAILURE;
#ifdef R6_DEV_UPDATE_PREVIEW
        if (!HGWaitForPreviousDev()) return EXIT_FAILURE;
#endif
#endif
        if (blood_thread_enter() != 0) return EXIT_FAILURE;
#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
        int demo = dp_demo_prepare();
        if (demo <= 0) {
            blood_thread_leave();
            return demo == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
        }
#endif
        uint64_t result = hg_main();
        if (blood_last_trap_code() != 0) {
            NSLog(@"Blood error: %s", blood_last_trap_msg());
            result = EXIT_FAILURE;
        }
        blood_thread_leave();
        return result == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
    }
}
#endif
