#import "ProfilerCounters.h"
#import <os/lock.h>

static os_unfair_lock counterLock = OS_UNFAIR_LOCK_INIT;
static HGProfilerCounters counters;

HGProfilerCounters HGReadProfilerCounters(void) {
    os_unfair_lock_lock(&counterLock);
    HGProfilerCounters snapshot = counters;
    os_unfair_lock_unlock(&counterLock);
    return snapshot;
}

void HGRecordProfilerTraffic(uint64_t sent, uint64_t received) {
    if (!sent && !received) return;
    os_unfair_lock_lock(&counterLock);
    counters.sent = HGSumProfilerBytes(counters.sent, sent);
    counters.received = HGSumProfilerBytes(counters.received, received);
    os_unfair_lock_unlock(&counterLock);
}

void HGSetProfilerEditorBytes(uint64_t bytes) {
    os_unfair_lock_lock(&counterLock);
    counters.editor = bytes;
    os_unfair_lock_unlock(&counterLock);
}
