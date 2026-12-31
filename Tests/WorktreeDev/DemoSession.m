#if !defined(R6_BLOOD_DEMO) || defined(R6_RELEASE) || defined(R6_BLOOD_TESTS)
#error Worktree demos must only be linked into an isolated demo executable.
#endif

#import <AppKit/AppKit.h>
#include "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#include <unistd.h>

extern uint64_t dp_backend_handle(void);
extern void dp_helper_stop(void);
extern void dp_worker_cancel(uint64_t);
extern NSDictionary *dp_demo_peer(void);
extern bool dp_demo_receive(void);
extern bool dp_demo_open(NSDictionary *, NSString *, bool);
extern void dp_demo_approvals(NSWindow *, NSString *, bool);

static NSDictionary *session;
static NSString *mode;
static BOOL approval;
static dispatch_source_t parent;

static int demoFailed(NSString *reason, BOOL verify) {
    fprintf(stderr, "데모 준비 실패 · %s\n", reason.UTF8String);
    if (!verify) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = reason;
        [alert runModal];
    }
    return -1;
}

static NSDictionary *prepareSession(NSString *scenario, bool verify) {
    if (!dp_demo_receive()) return nil;
    NSMutableDictionary *task = [@{@"mode":mode, @"scenario":scenario, @"verify":@(verify)} mutableCopy];
    NSDictionary *peer = dp_demo_peer();
    if (peer) {
        for (NSString *key in @[@"token", @"account", @"workspace", @"document"]) task[key] = peer[key];
    }
    NSData *input = [NSJSONSerialization dataWithJSONObject:task options:0 error:nil];
    uint64_t handle = dp_backend_handle();
    if (!handle || !input.length) return nil;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:60];
    bool begin = true;
    while (deadline.timeIntervalSinceNow > 0) {
        uint8_t output[16384];
        uint64_t size = r6_demo_step(handle, begin, input.bytes, input.length, output, sizeof(output));
        if (blood_last_trap_code() || size > sizeof(output)) return nil;
        if (size) {
            NSData *data = [NSData dataWithBytes:output length:size];
            id result = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            return [result isKindOfClass:NSDictionary.class] ? result : nil;
        }
        begin = false;
        [NSThread sleepForTimeInterval:0.01];
    }
    dp_worker_cancel(UINT64_MAX);
    return @{@"error":@"데모 준비 시간이 초과되었습니다."};
}

static uint64_t number(NSString *key) { return [session[key] unsignedLongLongValue]; }

int dp_demo_prepare(void) {
    BOOL verify = [NSProcessInfo.processInfo.arguments containsObject:@"--prepare"];
    NSBundle *bundle = NSBundle.mainBundle;
    mode = [bundle objectForInfoDictionaryKey:@"R6BloodDemo"];
    NSString *scenario = [bundle objectForInfoDictionaryKey:@"R6TransferScenario"] ?: @"";
    if (![@[@"demo", @"requests", @"transfer"] containsObject:mode]) return demoFailed(@"데모 모드를 확인하세요.", verify);
    approval = [scenario isEqualToString:@"approval"];
    session = prepareSession(scenario, verify);
    if (!number(@"document")) {
        dp_helper_stop();
        return demoFailed(session[@"error"] ?: @"워크스페이스를 열 수 없습니다.", verify);
    }
    if (!verify) return 1;
    BOOL valid = hg_demo_verify(number(@"document"), number(@"destination"), number(@"plan"), number(@"quote"));
    if (!valid || blood_last_trap_code()) {
        dp_helper_stop();
        return demoFailed(@"예제 문서와 탐색기 선택을 확인하지 못했습니다.", YES);
    }
    for (NSString *name in session[@"accounts"]) {
        if (!dp_demo_open(session, name, true)) {
            dp_helper_stop();
            return demoFailed([name stringByAppendingString:@" 계정 준비 실패"], YES);
        }
    }
    dp_helper_stop();
    puts("데모 검사 통과");
    return 0;
}

@interface DemoActions : NSObject
@end
@implementation DemoActions
- (void)openAccount:(NSMenuItem *)item {
    if (!dp_demo_open(session, item.representedObject, false)) demoFailed(@"다른 계정 창을 열 수 없습니다.", NO);
}
- (void)approvals:(NSMenuItem *)sender {
    NSWindow *window = NSApp.keyWindow;
    if (window && !window.attachedSheet) dp_demo_approvals(window, session[@"source"], dp_demo_peer() != nil);
}
@end

static void arrangeWindow(NSWindow *window, bool right) {
    if (right) {
        parent = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, getppid(), DISPATCH_PROC_EXIT, dispatch_get_main_queue());
        dispatch_source_set_event_handler(parent, ^{ [NSApp terminate:nil]; });
        dispatch_resume(parent);
    }
    window.subtitle = session[@"email"];
    [window setFrameAutosaveName:@""];
    NSRect bounds = NSInsetRect(window.screen.visibleFrame, 8, 16);
    BOOL pair = !number(@"destination") || approval;
    CGFloat width = pair ? MAX(630, MIN(920, floor(bounds.size.width / 2) - 4)) : MIN(bounds.size.width, 1100);
    CGFloat height = MIN(800, bounds.size.height);
    CGFloat left = right ? NSMaxX(bounds) - width : NSMinX(bounds);
    CGFloat x = pair ? left : NSMidX(bounds) - width / 2;
    [window setFrame:NSMakeRect(x, NSMidY(bounds) - height / 2, width, height) display:YES];
}

void dp_demo_present(void *object, uint64_t handle) {
    static DemoActions *actions;
    actions = [DemoActions new];
    NSWindow *window = (__bridge NSWindow *)object;
    NSMenu *menu = [NSApp.mainMenu itemWithTitle:@"파일"].submenu;
    if (!menu || !window.screen || !hg_query(handle, HGReady)) { demoFailed(@"데모 창을 확인하세요.", NO); return; }
    bool right = dp_demo_peer() != nil;
    bool requests = [mode isEqualToString:@"requests"];
    arrangeWindow(window, right);
    if (hg_query(handle, HGDocument) != number(@"document")) {
        hg_action(handle, HGOpenDocument, number(@"document"), 0, UINT64_MAX, 0, 0, 0, NULL, 0);
    }
    if (number(@"destination")) {
        if (!hg_demo_transfer(handle, number(@"destination"), number(@"plan"), number(@"quote"))) {
            demoFailed(@"이관 예제를 찾지 못했습니다.", NO);
            return;
        }
    } else if (!approval && number(@"cursor")) {
        hg_action(handle, HGSelect, number(@"cursor"), 0, UINT64_MAX, 0, 0, 0, NULL, 0);
        if (requests && right) hg_action(handle, HGSidebar, HGToolInbox, HGPanelShow, UINT64_MAX, 0, 0, 0, NULL, 0);
    }
    if (approval) [menu addItemWithTitle:@"이동·복사 요청…" action:@selector(approvals:) keyEquivalent:@""].target = actions;
    NSDictionary *labels = @{@"jun":@"준", @"yuna":@"유나", @"tae":@"태", @"mina":@"미나"};
    NSArray *accounts = session[@"accounts"];
    for (NSUInteger i = 0; i < accounts.count; ++i) {
        NSString *name = accounts[i];
        NSString *title = [labels[name] stringByAppendingString:@"의 창 열기"];
        NSString *key = requests ? [@(i + 2) stringValue] : @"j";
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(openAccount:) keyEquivalent:key];
        item.representedObject = name;
        item.target = actions;
    }
    if (accounts.count && !dp_demo_open(session, accounts.firstObject, false)) demoFailed(@"다른 계정 창을 열 수 없습니다.", NO);
}
