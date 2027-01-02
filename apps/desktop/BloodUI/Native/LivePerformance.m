#import "InputView.h"
#import "LiveFrames.h"
#import "Profiler/Storage.h"

static void publishSample(HGInputView *view, double stamp, double memory, double cpu, HGLiveFrameSample *total) {
    HGLiveFrameSample frame = [(HGLiveLayer *)view.layer takeSample];
    HGMergeFrameSample(total, frame);
    const double values[] = {memory, cpu, frame.metal, frame.fps, frame.render, frame.peak, frame.gpu};
    uint64_t session = view.sessionHandle;
    // Use the session handle here. Asking a view for its editor handle
    // would switch the document binding on every tick.
    if (hg_live_sample(session, view.workspaceID, stamp, values, sizeof(values) / sizeof(*values), frame.idle)) {
        [view paintLiveSample];
    }
}

NSTimer *HGStartLivePerformance(HGInputView *primary) {
    // Use one pair of CPU readings for every workspace window. Common modes
    // keep ticking through drags. A busy main thread coalesces missed ticks.
    __weak HGInputView *owner = primary;
    __block HGProfilerReading previous = {0};
    HGReadProcessUsage(&previous);
    NSTimer *timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *tick) {
        uint64_t session = owner.sessionHandle;
        if (!session) { [tick invalidate]; return; }
        double stamp = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9;
        HGProfilerReading current = {0};
        HGLiveFrameSample total = {.fps = -1, .render = -1, .peak = -1, .gpu = -1};
        BOOL read = NO;
        double cpu = -1, memory = -1;
        for (NSWindow *window in NSApp.windows) {
            if (![window.initialFirstResponder isKindOfClass:HGInputView.class]) continue;
            HGInputView *view = (HGInputView *)window.initialFirstResponder;
            if (view.sessionHandle != session) continue;
            [view updateLiveVisibility];
            if (!view.measuresFrames) continue;
            if (!read) {
                read = YES;
                if (HGReadProcessUsage(&current)) {
                    memory = current.footprint;
                    if (previous.uptime > 0) cpu = HGCPUPercent(previous, current);
                }
            }
            publishSample(view, stamp, memory, cpu, &total);
        }
        if (total.fps >= 0 || total.submissions || total.completions) {
            HGRecordProfilerFrames(NSDate.date.timeIntervalSince1970, total);
        }
        previous = current;
    }];
    timer.tolerance = 0.05;
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    return timer;
}
