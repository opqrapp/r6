#import "InputView.h"

#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
extern int dp_demo_prepare(void);
extern void dp_demo_present(void *window, uint64_t handle);
#endif

#ifdef R6_RELEASE
extern void dp_updates_start(uint64_t handle);
extern void dp_updates_stop(void);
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
@property (nonatomic) NSRect workspaceFrame;
@property (nonatomic) BOOL loginWindow;
@property (nonatomic, copy) NSString *savedFrameName;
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
    _window.title = @"닷빔";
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
#ifdef R6_RELEASE
    dp_updates_start(_view.handle);
#endif
}

- (void)windowDidBecomeKey:(NSNotification *)notification { [_view refreshFocus]; }
- (void)windowDidResignKey:(NSNotification *)notification { [_view refreshFocus]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)notification { [_view paint]; }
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

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    // Return through hg_main so Blood releases the editor before process exit.
    if (!flushWorkspaceWindows() || !flushFileWindows() || ![_view flushEdits]) return NSTerminateCancel;
#ifdef R6_RELEASE
    if (requestedServer && (!canSwitchUpdateServer() || !dp_choose_server(requestedServer))) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"서버를 변경할 수 없습니다.";
        alert.informativeText = @"계정 및 업데이트 상태를 확인하고 다시 시도하세요.";
        [alert runModal];
        return NSTerminateCancel;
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

// Preserve the user's workspace frame while presenting the login prompt.
void adjustLoginWindow(HGInputView *view) {
    HGApplication *app = (HGApplication *)NSApp.delegate;
    if (![app isKindOfClass:HGApplication.class] || app.view != view) return;
    NSWindow *window = app.window;
    BOOL login = hg_query(view.handle, HGLoginActive) != 0;
    if (app.loginWindow == login || (window.styleMask & NSWindowStyleMaskFullScreen)) return;
    app.loginWindow = login;
    if (login) {
        app.workspaceFrame = window.frame;
        app.savedFrameName = window.frameAutosaveName;
        [window setFrameAutosaveName:@""];
        window.contentMinSize = NSMakeSize(424, 262);
        window.styleMask &= ~NSWindowStyleMaskResizable;
        [window setContentSize:NSMakeSize(424, 262)];
        [window center];
    } else {
        window.styleMask |= NSWindowStyleMaskResizable;
        window.contentMinSize = app.minimum;
        [window setFrame:app.workspaceFrame display:YES];
        if (app.savedFrameName.length) [window setFrameAutosaveName:app.savedFrameName];
    }
    [window makeFirstResponder:view];
}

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
    [app run];
#ifdef R6_RELEASE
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
