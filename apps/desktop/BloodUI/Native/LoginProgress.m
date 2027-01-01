#import "InputView.h"
#import <objc/runtime.h>

static char progressKey, openingKey;

static BOOL animateProgress(HGInputView *view) {
    return hg_query(view.handle, HGMotionEnabled) == 1 &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

void updateLoginProgress(HGInputView *view, BOOL running) {
    NSTimer *timer = objc_getAssociatedObject(view, &progressKey);
    BOOL active = running && view.window && view.handle;
    BOOL opening = active && hg_query(view.handle, HGOpening);
    BOOL login = active && hg_query(view.handle, HGLoginWaiting);
    if (!opening && !(login && animateProgress(view))) {
        [timer invalidate];
        if (timer) objc_setAssociatedObject(view, &progressKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    // Restore, credential persistence and workspace open share a single delay.
    if (timer && [objc_getAssociatedObject(view, &openingKey) boolValue] == opening &&
        (timer.valid || !animateProgress(view))) return;
    [timer invalidate];
    __weak HGInputView *weak = view;
    timer = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *clock) {
        HGInputView *target = weak;
        if (!target.window || !target.handle || !hg_query(target.handle, opening ? HGOpening : HGLoginWaiting)) {
            [clock invalidate];
            return;
        }
        // Reduced motion still gets the initial status text.
        if (!animateProgress(target)) [clock invalidate];
        uint64_t millis = (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000);
        if (hg_login_tick(target.handle, millis) && (target.window.occlusionState & NSWindowOcclusionStateVisible))
            [target paint];
    }];
    if (opening) timer.fireDate = [NSDate dateWithTimeIntervalSinceNow:0.3];
    objc_setAssociatedObject(view, &openingKey, @(opening), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &progressKey, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSDefaultRunLoopMode];
}
