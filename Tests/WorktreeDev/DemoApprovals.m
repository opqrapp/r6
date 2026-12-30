#if !defined(R6_BLOOD_DEMO) || defined(R6_RELEASE) || defined(R6_BLOOD_TESTS)
#error Worktree demos must only be linked into an isolated demo executable.
#endif

#import <AppKit/AppKit.h>
#include "outline.h"

extern uint64_t dp_backend_handle(void);
extern void dp_worker_cancel(uint64_t);

static BOOL pending;

static void notice(NSWindow *window, NSString *text) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"기획 · 이동·복사 요청";
    alert.informativeText = text;
    [alert beginSheetModalForWindow:window completionHandler:nil];
}

typedef void (^ApprovalCallback)(NSArray *);

static void request(NSWindow *window, NSData *data, BOOL begin, NSDate *deadline, ApprovalCallback completed) {
    if (!window.visible || deadline.timeIntervalSinceNow <= 0) {
        dp_worker_cancel(UINT64_MAX - 1);
        pending = NO;
        if (window.visible) notice(window, @"요청 시간이 초과되었습니다.");
        return;
    }
    NSMutableData *output = [NSMutableData dataWithLength:1024 * 1024];
    uint64_t size = r6_demo_approval(dp_backend_handle(), begin, data.bytes, data.length, output.mutableBytes, output.length);
    if (blood_last_trap_code() || size > output.length) {
        pending = NO;
        notice(window, @"요청 내용을 확인할 수 없습니다.");
        return;
    }
    if (!size) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            request(window, data, NO, deadline, completed);
        });
        return;
    }
    pending = NO;
    output.length = size;
    NSDictionary *reply = [NSJSONSerialization JSONObjectWithData:output options:0 error:nil];
    if ([reply[@"error"] length]) { notice(window, reply[@"error"]); return; }
    if (![reply[@"items"] isKindOfClass:NSArray.class]) { notice(window, @"요청 내용을 확인할 수 없습니다."); return; }
    if (completed) completed(reply[@"items"]);
}

static void sendRequest(NSWindow *window, NSDictionary *payload, ApprovalCallback completed) {
    if (pending) return;
    pending = YES;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    request(window, data, YES, [NSDate dateWithTimeIntervalSinceNow:60], completed);
}

static NSString *verb(NSDictionary *item) { return [item[@"move"] boolValue] ? @"이동" : @"복사"; }

static void review(NSWindow *window, NSString *source, bool admin, NSDictionary *item) {
    BOOL approved = [item[@"approved"] boolValue];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"%@ · %@ 요청", item[@"requester"], verb(item)];
    NSString *effect = approved ? @"취소하면 다시 승인받아야 합니다." : @"승인 후 요청자가 한 번 전송할 수 있습니다.";
    alert.informativeText = [NSString stringWithFormat:@"기획 → %@\n%@\n\n%@", item[@"destination"],
                             [item[@"names"] componentsJoinedByString:@"\n"], effect];
    [alert addButtonWithTitle:@"닫기"].keyEquivalent = @"\033";
    if (admin && !approved) {
        [alert addButtonWithTitle:@"승인"];
        [alert addButtonWithTitle:@"거절"].hasDestructiveAction = YES;
    } else {
        [alert addButtonWithTitle:admin ? @"승인 취소" : @"요청 취소"].hasDestructiveAction = YES;
    }
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertSecondButtonReturn && response != NSAlertThirdButtonReturn) return;
        NSString *action = admin ? @"reject" : @"cancel";
        if (admin && !approved && response == NSAlertSecondButtonReturn) action = @"approve";
        sendRequest(window, @{@"source":source, @"admin":@(admin), @"item":item, @"action":action}, nil);
    }];
}

void dp_demo_approvals(NSWindow *window, NSString *source, bool admin) {
    sendRequest(window, @{@"source":source, @"admin":@(admin)}, ^(NSArray *items) {
        if (!items.count) { notice(window, @"표시할 요청이 없습니다."); return; }
        NSPopUpButton *picker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 360, 26) pullsDown:NO];
        for (NSDictionary *item in items) {
            NSString *status = [item[@"approved"] boolValue] ? @"승인됨" : @"대기";
            NSString *title = [NSString stringWithFormat:@"%@ · %@ · %@ · %@", status, verb(item),
                               [item[@"names"] firstObject], item[@"requester"]];
            [picker.menu addItemWithTitle:title action:NULL keyEquivalent:@""];
        }
        [picker selectItemAtIndex:0];
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"기획 · 이동·복사 요청";
        alert.accessoryView = picker;
        [alert addButtonWithTitle:@"요청 보기"];
        [alert addButtonWithTitle:@"닫기"].keyEquivalent = @"\033";
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            NSInteger i = picker.indexOfSelectedItem;
            if (response == NSAlertFirstButtonReturn && i >= 0 && (NSUInteger)i < items.count) {
                review(window, source, admin, items[i]);
            }
        }];
    });
}
