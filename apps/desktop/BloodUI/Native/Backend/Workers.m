#import <Foundation/Foundation.h>

// A worker receives a detached copy of the request. It never captures a
// mutable editor, backend or SQLite connection from the main thread.
#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
extern void r6_demo_worker(uint64_t, const uint8_t *, size_t);
#endif
extern int32_t blood_thread_enter(void);
extern void blood_thread_leave(void);
extern void r6_worker_run(uint64_t, uint64_t, const uint8_t *, size_t);

@interface DPJob : NSObject
@property(nonatomic) dispatch_group_t group;
@property(nonatomic) dispatch_semaphore_t cancellation;
@property(nonatomic) NSData *result;
@end
@implementation DPJob
@end

static NSMutableDictionary<NSNumber *, DPJob *> *jobs(void) {
    static dispatch_once_t once;
    static NSMutableDictionary *active;
    dispatch_once(&once, ^{ active = [NSMutableDictionary new]; });
    return active;
}

static DPJob *jobFor(uint64_t key) {
    @synchronized (jobs()) { return jobs()[@(key)]; }
}

static _Thread_local uint64_t activeKey;
bool dp_find_task_cancelled(void) { return activeKey != 0 && jobFor(activeKey) == nil; }

bool dp_worker_submit(uint64_t key, uint64_t kind, const uint8_t *bytes, size_t size) {
    DPJob *job = [DPJob new];
    job.group = dispatch_group_create();
    job.cancellation = dispatch_semaphore_create(0);
    NSData *request = [NSData dataWithBytes:bytes length:size];
    @synchronized (jobs()) {
        if (!key || jobs()[@(key)]) return false;
        jobs()[@(key)] = job;
        dispatch_group_async(job.group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                activeKey = key;
                if (jobFor(key) != job) return;
#ifndef R6_BLOOD_UNIT
                if (blood_thread_enter() != 0) return;
#endif
                {
#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
                    if (kind == UINT64_MAX) r6_demo_worker(key, request.bytes, request.length);
                    else
#endif
                    r6_worker_run(key, kind, request.bytes, request.length);
#ifndef R6_BLOOD_UNIT
                    blood_thread_leave();
#endif
                }
                activeKey = 0;
            }
        });
    }
    return true;
}

void dp_worker_finish(uint64_t key, const uint8_t *bytes, size_t size) {
    jobFor(key).result = [NSData dataWithBytes:bytes length:size];
}

void dp_worker_cancel(uint64_t key) {
    @synchronized (jobs()) {
        DPJob *old = jobs()[@(key)];
        if (!old) return;
        [jobs() removeObjectForKey:@(key)];
        dispatch_semaphore_signal(old.cancellation);
    }
}

bool dp_worker_delay(uint64_t key, uint64_t ms) {
    DPJob *job = jobFor(key);
    if (!job || ms > INT64_MAX / NSEC_PER_MSEC) return false;
    if (!ms) return true;
    dispatch_time_t end = dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC);
    return dispatch_semaphore_wait(job.cancellation, end) != 0 && jobFor(key) == job;
}

// -1 means pending. Copy and release only if the entire response fits.
int64_t dp_worker_collect(uint64_t key, bool wait, uint8_t *bytes, size_t capacity) {
    DPJob *job = jobFor(key);
    if (!job) return -2;
    if (dispatch_group_wait(job.group, wait ? DISPATCH_TIME_FOREVER : DISPATCH_TIME_NOW)) return -1;
    @synchronized (jobs()) {
        if (jobs()[@(key)] != job) return -2;
        NSData *result = job.result;
        if (result.length <= capacity) {
            if (result.length) memcpy(bytes, result.bytes, result.length);
            [jobs() removeObjectForKey:@(key)];
        }
        return result ? (int64_t)result.length : -2;
    }
}

// Notify only after the group completes so the main thread can collect
// immediately. A cancelled request must not wake a new owner of the key.
static void notifyWhenReady(uint64_t key, NSNotificationName name, NSDictionary *info) {
    DPJob *job = jobFor(key);
    if (!job) return;
    dispatch_group_notify(job.group, dispatch_get_main_queue(), ^{
        if (jobFor(key) != job) return;
        [NSNotificationCenter.defaultCenter postNotificationName:name object:nil userInfo:info];
    });
}

void dp_worker_notify_startup(uint64_t key) {
    notifyWhenReady(key, @"R6DesktopStartupReady", @{@"key": @(key)});
}

void dp_worker_notify_find(uint64_t key, uint64_t window, uint64_t ticket) {
    notifyWhenReady(key, @"R6DesktopFindReady", @{@"window": @(window), @"ticket": @(ticket)});
}

void dp_worker_notify_workspace(uint64_t key, uint64_t window, uint64_t document) {
    notifyWhenReady(key, @"R6DesktopWorkspaceReady", @{@"window": @(window), @"document": @(document)});
}
