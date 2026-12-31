#import "InputView.h"
#import <objc/runtime.h>

static char progressKey;

static BOOL wantsProgress(HGInputView *view) {
    return view.window && view.handle && hg_query(view.handle, HGLoginWaiting) == 1 &&
        hg_query(view.handle, HGMotionEnabled) == 1 && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

void updateLoginProgress(HGInputView *view, BOOL running) {
    NSTimer *timer = objc_getAssociatedObject(view, &progressKey);
    if (!running || !wantsProgress(view)) {
        [timer invalidate];
        if (timer) objc_setAssociatedObject(view, &progressKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (timer.valid) return;
    __weak HGInputView *weak = view;
    timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *clock) {
        HGInputView *target = weak;
        if (!wantsProgress(target)) { [clock invalidate]; return; }
        if (!(target.window.occlusionState & NSWindowOcclusionStateVisible)) return;
        uint64_t millis = (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000);
        if (hg_login_tick(target.handle, millis)) [target paint];
    }];
    objc_setAssociatedObject(view, &progressKey, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
