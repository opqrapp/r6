#import "SessionSheets.h"
#import <Foundation/Foundation.h>
#import <assert.h>

extern bool dp_worker_submit(uint64_t, uint64_t, const uint8_t *, size_t);
extern void dp_worker_notify_startup(uint64_t);
extern int64_t dp_worker_collect(uint64_t, bool, uint8_t *, size_t);
extern void dp_worker_cancel(uint64_t);

// An unsupported request yields a small error, without touching the network.
static void submit(uint64_t key) {
    assert(dp_worker_submit(key, UINT64_MAX, (const uint8_t *)"", 0));
    // Wait for completion without consuming the reply or running the main queue.
    assert(dp_worker_collect(key, true, NULL, 0) > 0);
    dp_worker_notify_startup(key);
}

static void test_session_presentations(void) {
    __block NSUInteger cancellations = 0;
    __block NSUUID *next;
    __block NSUUID *otherWindow;
    NSUUID *unrelated = HGTrackPresentation(2, ^{ assert(false); });
    NSUUID *first = HGTrackPresentation(1, ^{
        // Closing a sheet may synchronously deliver another window's pending OK.
        assert(!HGFinishPresentation(1, otherWindow));
        next = HGTrackPresentation(1, ^{ assert(false); });
        cancellations++;
    });
    otherWindow = HGTrackPresentation(1, ^{ cancellations++; });
    assert(!HGFinishPresentation(2, first));
    HGInvalidatePresentations(1);
    assert(cancellations == 2 && !HGFinishPresentation(1, first));
    assert(!HGFinishPresentation(1, otherWindow) && HGFinishPresentation(1, next));
    assert(!HGFinishPresentation(1, next) && HGFinishPresentation(2, unrelated));
    HGInvalidatePresentations(1);
    assert(cancellations == 2);
}

void test_startup_events(void) {
    test_session_presentations();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    __block NSUInteger calls = 0;
    id observer = [center addObserverForName:@"R6DesktopStartupReady" object:nil queue:nil
        usingBlock:^(NSNotification *note) {
            assert(NSThread.isMainThread && [note.userInfo[@"key"] isEqual:@3]);
            calls++;
        }];
    submit(1);
    dp_worker_cancel(1);
    submit(2);
    uint8_t bytes[1024];
    assert(dp_worker_collect(2, false, bytes, sizeof(bytes)) > 0);
    submit(3);
    dp_worker_cancel(3);
    submit(3);
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!drained && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    [center removeObserver:observer];
    assert(drained && calls == 1);
    assert(dp_worker_collect(3, false, bytes, sizeof(bytes)) > 0);
}
