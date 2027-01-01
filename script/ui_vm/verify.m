#import <AppKit/AppKit.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <libproc.h>
#import <notify.h>
#import <time.h>
#import <unistd.h>

static void fail(NSString *reason) __attribute__((noreturn));
static void fail(NSString *reason) {
    fprintf(stderr, "UI 확인 실패. %s\n", reason.UTF8String);
    exit(EXIT_FAILURE);
}

static BOOL waitUntil(unsigned seconds, BOOL (^complete)(void)) {
    uint64_t deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC) + seconds * NSEC_PER_SEC;
    while (!complete()) {
        if (clock_gettime_nsec_np(CLOCK_MONOTONIC) >= deadline) return NO;
        // Launch Services delivers state changes on the main run loop.
        @autoreleasepool {
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        }
    }
    return YES;
}

static BOOL runs(pid_t pid, NSString *path) {
    char buffer[PROC_PIDPATHINFO_MAXSIZE];
    return proc_pidpath(pid, buffer, sizeof(buffer)) > 0 && [@(buffer) isEqualToString:path];
}

static pid_t serverPID(pid_t app, NSString *path) {
    pid_t children[32] = {0};
    int count = proc_listchildpids(app, children, sizeof(children));
    for (int i = 0; i < MIN(count, 32); i++) {
        if (children[i] > 0 && runs(children[i], path)) return children[i];
    }
    return 0;
}

static BOOL visibleWindow(pid_t pid) {
    CGWindowListOption options = kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements;
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(options, kCGNullWindowID));
    for (NSDictionary *window in windows) {
        if (![window[(__bridge id)kCGWindowOwnerPID] isEqual:@(pid)] ||
            ![window[(__bridge id)kCGWindowLayer] isEqual:@0] ||
            [window[(__bridge id)kCGWindowAlpha] doubleValue] <= 0) continue;
        NSDictionary *bounds = window[(__bridge id)kCGWindowBounds];
        double width = [bounds[@"Width"] doubleValue], height = [bounds[@"Height"] doubleValue];
        if (width >= 630 && height >= 340) return YES;
    }
    return NO;
}

static NSRunningApplication *openApp(NSURL *bundle) {
    NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
    config.environment = @{@"CFFIXED_USER_HOME": bundle.URLByDeletingLastPathComponent.path,
                           @"R6_VERIFY_STARTUP": @"1"};
    config.createsNewApplicationInstance = YES;
    config.activates = YES;
    config.promptsUserIfNeeded = NO;
    config.addsToRecentItems = NO;
    __block NSRunningApplication *result;
    __block NSError *failure;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:bundle configuration:config
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                result = app;
                failure = error;
            });
        }];
    if (!waitUntil(15, ^BOOL{ return result || failure; })) fail(@"15초 안에 앱을 열지 못했습니다.");
    if (!result) fail(failure.localizedDescription ?: @"앱 실행 오류");
    return result;
}

static void verifyApp(NSRunningApplication *previous, BOOL shared) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *folder = [NSURL fileURLWithPath:files.currentDirectoryPath].URLByResolvingSymlinksInPath;
    NSURL *parent = folder.URLByDeletingLastPathComponent;
    BOOL native = [parent.lastPathComponent isEqualToString:@".build"] && [folder.lastPathComponent hasPrefix:@"verify."];
    BOOL guest = shared && [parent.path isEqualToString:files.homeDirectoryForCurrentUser.path] &&
        [folder.lastPathComponent hasPrefix:@"r6-ui."];
    if (!native && !guest) fail(@"검증용 임시 폴더를 확인하세요.");
    NSURL *bundle = [folder URLByAppendingPathComponent:@"Dev.app"];
    NSString *prefix = @"com.opqrapp.r6.dev.";
    NSString *identifier = [NSBundle bundleWithURL:bundle].bundleIdentifier;
    if (![bundle.URLByResolvingSymlinksInPath.path isEqualToString:bundle.path] || ![identifier hasPrefix:prefix])
        fail(@"검증용 Dev.app이 없습니다.");
    BOOL sync = [identifier hasSuffix:@".sync"];
    NSString *uuid = [identifier substringFromIndex:prefix.length];
    if (sync) uuid = [uuid substringToIndex:uuid.length - 5];
    if (![[NSUUID alloc] initWithUUIDString:uuid] ||
        [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier].count)
        fail(@"사용 중이지 않은 검증용 앱 식별자가 필요합니다.");

    // A blank opening frame has the same bounds as the login prompt and the editor.
    NSString *event = [identifier stringByAppendingString:sync ? @".login" : @".document"];
    __block BOOL reached = NO;
    int token;
    if (notify_register_dispatch(event.UTF8String, &token, dispatch_get_main_queue(), ^(int unused) {
        reached = YES;
    }) != NOTIFY_STATUS_OK) fail(@"시작 상태를 확인할 수 없습니다.");
    NSRunningApplication *app = openApp(bundle);
    pid_t pid = app.processIdentifier;
    if (pid <= 0 || ![app.bundleIdentifier isEqualToString:identifier] ||
        ![app.bundleURL.URLByResolvingSymlinksInPath.path isEqualToString:bundle.path] ||
        !runs(pid, [bundle.path stringByAppendingPathComponent:@"Contents/MacOS/r6"]))
        fail(@"실행된 앱이 검증용 Dev.app과 다릅니다.");
    NSString *helper = [bundle.path stringByAppendingPathComponent:@"Contents/Helpers/r6-sync-server"];
    __block pid_t server = 0;
    BOOL (^foreground)(void) = ^BOOL{
        return app.active && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
    };
    BOOL ready = waitUntil(15, ^BOOL{
        if (app.terminated) return YES;
        server = serverPID(pid, helper);
        return reached && server && app.finishedLaunching && foreground() && visibleWindow(pid);
    });
    notify_cancel(token);
    BOOL exited = app.terminated;
    BOOL active = foreground();
    if (native && active && !previous.terminated) [previous activateWithOptions:0];
    if (!app.terminated) [app terminate];
    if (!waitUntil(5, ^BOOL{ return app.terminated && (!server || !runs(server, helper)); }))
        fail(@"앱 또는 전용 서버가 5초 안에 종료되지 않았습니다.");
    if (exited) fail(@"창을 확인하기 전에 앱이 종료되었습니다.");
    if (!server) fail(@"앱의 자식 프로세스에서 전용 서버를 찾지 못했습니다.");
    if (!active) fail(@"앱이 전면에 표시되지 않았습니다.");
    if (!reached) fail(sync ? @"로그인 화면을 확인하지 못했습니다." : @"편집할 문서가 준비되지 않았습니다.");
    if (!ready) fail(@"앱이 15초 안에 메인 창을 표시하지 않았습니다.");
    printf("Dev.app(%d) 전면 창과 전용 서버(%d) 실행·종료 확인\n", pid, server);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        uid_t uid = 0;
        NSString *user = CFBridgingRelease(SCDynamicStoreCopyConsoleUser(NULL, &uid, NULL));
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        if (!user || !uid || uid != getuid() || !NSScreen.screens.count || !front ||
            [front.bundleIdentifier isEqualToString:@"com.apple.loginwindow"])
            fail(@"로그인한 사용자 화면이 필요합니다.");
        BOOL shared = [NSFileManager.defaultManager fileExistsAtPath:@"/Volumes/My Shared Files/r6-ui"];
        if (argc == 2 && !strcmp(argv[1], "ready")) {
            if (!shared) fail(@"게스트 공유 폴더가 필요합니다.");
        } else if (argc == 2 && !strcmp(argv[1], "app")) {
            verifyApp(front, shared);
        } else {
            fail(@"usage: verify ready|app");
        }
    }
    return EXIT_SUCCESS;
}
