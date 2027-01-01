#import "Checks.h"
#import "InputView.h"
#import <assert.h>

extern uint64_t test_init(void);
extern void captureMenus(HGInputView *view, NSString *directory);
extern void checkInspection(HGInputView *view);
extern void checkWorkspaceCreation(HGInputView *view);
extern void checkBloodEditing(HGInputView *view, NSArray<NSString *> *arguments);

extern void benchmarkBlood(HGInputView *view, NSArray<NSString *> *args);
static uint64_t workspaceSeed;

static void checkPanes(HGInputView *view) {
    uint64_t h = view.handle;
    uint64_t document = hg_query(h, HGDocument), tab = hg_query(h, HGCurrentTab);
    assert(document && tab);
    for (HGPaneDirection direction = HGPaneRight; direction <= HGPaneUp; ++direction) {
        assert(([view send:(HGEvent){.op = HGSplitPane, .a = direction} text:nil]));
        assert(hg_query(h, HGTabCount) == 2 && hg_query(h, HGDocument) == document && hg_query(h, HGCurrentTab) != tab);
        assert(hg_query(h, HGMainMenuState) & HGMultiplePanes);
        [view paint];
        assert([view send:(HGEvent){.op = HGCloseTab} text:nil]);
        assert(hg_query(h, HGTabCount) == 1 && hg_query(h, HGCurrentTab) == tab);
    }
}

// Make edits in another tab, then repeatedly split and close the original.
// The selected document, saved body and tab identity must survive every round trip.
static void checkWorkspace(HGInputView *view, uint64_t seed) {
    uint64_t h = view.handle, original = hg_query(h, HGDocument), tab = hg_query(h, HGCurrentTab);
    assert([view send:(HGEvent){.op = HGNewCollection} text:nil]);
    [view insertText:@"검사" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert([view send:(HGEvent){.op = HGNewline} text:nil]);
    NSData *snapshot = [[view textForKey:HGTextControls] dataUsingEncoding:NSUTF8StringEncoding];
    uint64_t folder = 0;
    for (NSDictionary *row in [NSJSONSerialization JSONObjectWithData:snapshot options:0 error:nil]) {
        if ([row[@"op"] integerValue] == HGToggleCollection) folder = [row[@"a"] unsignedLongLongValue];
    }
    assert(folder && ([view send:(HGEvent){.op = HGNewDocument, .a = folder} text:nil]));
    [view insertText:@"공간 전환 기록" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert([view send:(HGEvent){.op = HGNewline} text:nil]);
    uint64_t second = hg_query(h, HGDocument);
    assert(second && second != original);
    NSMutableString *body = [NSMutableString string];
    for (int i = 0; i < 12; ++i) {
        seed = seed * 6364136223846793005ULL + 1;
        NSString *part = (seed >> 32) % 2 ? @"가" : @"🍀";
        [body appendString:part];
        [view insertText:part replacementRange:NSMakeRange(NSNotFound, 0)];
        assert([view flushEdits]);
        assert(([view send:(HGEvent){.op = HGOpenDocument, .a = original} text:nil]));
        assert(hg_query(h, HGCurrentTab) == tab && [view textForKey:HGTextBody].length == 0);
        assert(([view send:(HGEvent){.op = HGSplitPane, .a = (seed >> 32) % (HGPaneUp + 1)} text:nil]));
        assert([view send:(HGEvent){.op = HGCloseTab} text:nil]);
        assert(([view send:(HGEvent){.op = HGOpenDocument, .a = second} text:nil]));
        assert([[view textForKey:HGTextBody] isEqualToString:body]);
        assert(([view send:(HGEvent){.op = HGMove, .a = HGMoveDocumentEnd} text:nil]));
    }
    assert([view send:(HGEvent){.op = HGCloseTab} text:nil]);
    assert(hg_query(h, HGCurrentTab) == tab && hg_query(h, HGTabCount) == 1);
}

static void checkPersonalCopy(HGInputView *view, BOOL restart) {
    NSString *text = @"개인 공간에 저장한 메모";
    assert(view.window.firstResponder == view && hg_query(view.handle, HGWritable));
    if (!restart) {
        assert([view textForKey:HGTextBody].length == 0);
        assert([view send:(HGEvent){.op = HGSelectAll} text:nil]);
        [view insertText:text replacementRange:NSMakeRange(NSNotFound, 0)];
        assert([view flushEdits]);
    }
    assert([[view textForKey:HGTextBody] isEqualToString:text] && !hg_query(view.handle, HGDirty));
}

// Exercise the production Metal host and NSTextInputClient with an isolated store.
// The regular app's entry point is excluded from this binary.
uint64_t hg_os_run(uint64_t h, double width, double height, double minW, double minH) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    BOOL profile = [args containsObject:@"--check-worktree"];
    assert(h && width >= minW && height >= minH);
    if (!profile) assert(test_init() == 1);
    NSApplication *app = NSApplication.sharedApplication;
    app.mainMenu = desktopMenu();
    NSRect frame = NSMakeRect(0, 0, width, height);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.restorable = NO;
    HGInputView *view = [[HGInputView alloc] initWithFrame:frame handle:h];
    assert(view);
    installWorkspaceChrome(window, view);
    [window makeKeyAndOrderFront:nil];
    assert([window makeFirstResponder:view]);
    registerWorkspace(view);
    [view start];
    assert(hg_query(h, HGReady) && hg_query(h, HGDocument));
    [view send:(HGEvent){.op = HGFocus, .a = YES} text:nil];
    if ([args containsObject:@"--no-motion"] && hg_query(h, HGMotionEnabled)) {
        assert(([view send:(HGEvent){.op = HGSetting, .a = HGSettingMotion} text:nil]));
        assert(!hg_query(h, HGMotionEnabled));
    }
    if (profile) {
        BOOL restart = [args containsObject:@"--restart"];
        checkPersonalCopy(view, restart);
        if (restart) checkWorkspaceCreation(view);
    } else if ([args containsObject:@"--history-memory"] || [args containsObject:@"--explorer-benchmark"] ||
               [args containsObject:@"--benchmark"]) {
        benchmarkBlood(view, args);
    } else {
        checkPanes(view);
        checkInspection(view);
        NSString *directory = NSProcessInfo.processInfo.environment[@"R6_UI3_CAPTURE"];
        if (directory.length && [args containsObject:@"--panes"]) captureMenus(view, directory);
        if (![args containsObject:@"--panes"] && ![[args.firstObject lastPathComponent] isEqualToString:@"editing-audit"]) {
            checkWorkspace(view, workspaceSeed);
        }
        if (![args containsObject:@"--panes"]) checkBloodEditing(view, args);
    }
    assert([view flushEdits]);
    [view stop];
    [view stopMotion];
    closeWorkspaceWindows();
    [window orderOut:nil];
    window.contentView = nil;
    return 0;
}

void runBloodWindowChecks(uint64_t seed) {
    assert(NSThread.isMainThread && getenv("CFFIXED_USER_HOME"));
    workspaceSeed = seed;
    BOOL nested = [NSProcessInfo.processInfo.arguments containsObject:@"--check-worktree"];
    if (!nested) assert(blood_thread_enter() == 0);
    uint64_t code = hg_main();
    if (blood_last_trap_code()) fprintf(stderr, "%s\n", blood_last_trap_msg());
    assert(!blood_last_trap_code() && code == 0);
    if (!nested) blood_thread_leave();
    puts("Blood 편집 창과 입력 검사 통과");
}
