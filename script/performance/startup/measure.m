// No NSApplication, NSWindow or Metal. WorkspaceDriver supplies a recording
// surface. Only the real startup workers, services and editor receive input.
#import <Foundation/Foundation.h>
#import "CommandQueries.h"
#import "outline.h"
#include <assert.h>
#include <math.h>
#include <time.h>

// The ordinary editor driver only expects inline attachments. The stock
// login scene can also draw the bundled Google button before editing begins.
void hg_os_image(uint64_t canvas, uint64_t document, uint64_t key, double x, double y, double w, double h,
                 double opacity, bool floating) {
    assert(canvas == 1 && (document || key == UINT64_MAX) && isfinite(x+y) && w > 0 && h > 0 && opacity > 0);
    (void)floating;
}

static uint64_t now(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static uint64_t start;

static bool send(uint64_t h, HGAction op, uint64_t a, const char *text) {
    bool ok = hg_action(h, op, a, 0, op == HGInsert ? UINT64_MAX : 0, 0, 0, 0,
                        (const uint8_t *)text, strlen(text));
    if (blood_last_trap_code()) {
        fprintf(stderr, "startup: %s\n", blood_last_trap_msg());
        abort();
    }
    return ok;
}

static NSString *readText(uint64_t h, HGTextKey key) {
    uint8_t bytes[4096];
    uint64_t size = hg_text(h, key, bytes, sizeof(bytes));
    assert(size <= sizeof(bytes));
    return [[NSString alloc] initWithBytes:bytes length:size encoding:NSUTF8StringEncoding];
}

uint64_t hg_os_run(uint64_t h, double width, double height, double minW, double minH) {
    assert(h && width >= minW && height >= minH);
    assert(send(h, HGFocus, 1, ""));
    __block NSUInteger wakes = 0, ticks = 0, prompts = 0;
    __block BOOL ready = NO;
    void (^poll)(void) = ^{
        if (ready) return;
        assert(NSThread.isMainThread);
        if (send(h, HGPoll, 0, "")) assert(hg_render(h, 1));
        if (hg_query(h, HGLoginActive)) prompts++;
        ready = hg_query(h, HGReady) && hg_query(h, HGDocument) && hg_query(h, HGWritable) && !hg_query(h, HGField);
    };
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id observer = nil;
    if (![NSProcessInfo.processInfo.arguments containsObject:@"timer"]) {
        observer = [center addObserverForName:@"R6DesktopStartupReady" object:nil queue:nil
            usingBlock:^(__unused NSNotification *note) { wakes++; poll(); }];
    }
    uint64_t dataStart = now();
    assert(send(h, HGStart, 0, ""));
    assert(hg_render(h, 1));
    uint64_t frame = now();
    // Same startup cadence as HGInputView: one immediate poll, then a timer.
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.75 repeats:YES block:^(__unused NSTimer *t) {
        ticks++;
        poll();
    }];
    poll();
    while (!ready && now() - start < 15 * NSEC_PER_SEC) {
        @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, true); }
    }
    uint64_t restored = now();
    [timer invalidate];
    if (observer) [center removeObserver:observer];
    if (!ready) {
        fprintf(stderr, "startup timed out: %s\n", readText(h, HGTextMessage).UTF8String);
        send(h, HGStop, 0, "");
        return 1;
    }
    BOOL restart = [NSProcessInfo.processInfo.arguments containsObject:@"restart"];
    NSString *before = readText(h, HGTextBody);
    assert([before isEqualToString:restart ? @"첫" : @""]);
    NSString *expected = restart ? @"첫줄" : @"첫";
    assert(send(h, HGInsert, 0, restart ? "줄" : "첫"));
    assert([readText(h, HGTextBody) isEqualToString:expected]);
    uint64_t edited = now();
    if (restart) {
        // Outside the measured interval. Let the ordinary refresh run with an
        // unsaved edit and check it did not replace the document or caret.
        uint64_t document = hg_query(h, HGDocument);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.75]];
        send(h, HGPoll, 0, "");
        assert(hg_query(h, HGDocument) == document && hg_query(h, HGSelectionStart) == expected.length);
        assert([readText(h, HGTextBody) isEqualToString:expected]);
    }
    assert(send(h, HGStop, 0, ""));
    printf("%.3f,%.3f,%.3f,%.3f,%lu,%lu,%lu\n", (dataStart-start)/1e6, (frame-start)/1e6,
           (restored-start)/1e6, (edited-start)/1e6, (unsigned long)wakes, (unsigned long)ticks,
           (unsigned long)prompts);
    return 0;
}

int main(void) {
    @autoreleasepool {
        NSString *home = NSProcessInfo.processInfo.environment[@"CFFIXED_USER_HOME"];
        assert(home.isAbsolutePath && [NSBundle.mainBundle.bundlePath hasPrefix:[home stringByAppendingString:@"/"]]);
        assert([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.opqrapp.r6.dev."]);
        assert(blood_thread_enter() == 0);
        if ([NSBundle.mainBundle.bundleIdentifier hasSuffix:@".sync"]) assert(r6_seed_launch());
        start = now();
        uint64_t result = hg_main();
        if (blood_last_trap_code()) fprintf(stderr, "%s\n", blood_last_trap_msg());
        assert(!blood_last_trap_code() && result == 0);
        [NSUserDefaults.standardUserDefaults synchronize];
        blood_thread_leave();
        return 0;
    }
}
