#import "ProfilerCounters.h"
#import <Foundation/Foundation.h>
#include <assert.h>

void HGCheckProfilerCounters(void) {
    HGProfilerCounters before = HGReadProfilerCounters();
    HGSetProfilerEditorBytes(8192);
    dispatch_apply(256, DISPATCH_APPLY_AUTO, ^(size_t index) {
        HGRecordProfilerTraffic(3, index % 2);
    });
    HGProfilerCounters after = HGReadProfilerCounters();
    assert(after.sent - before.sent == 768 && after.received - before.received == 128);
    assert(after.editor == 8192);
    HGSetProfilerEditorBytes(before.editor);
    assert(HGReadProfilerCounters().editor == before.editor);
    assert(HGSumProfilerBytes(UINT64_MAX - 3, 9) == UINT64_MAX);
}
