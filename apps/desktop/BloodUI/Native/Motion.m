#import <QuartzCore/QuartzCore.h>
#import "InputView.h"

static uint64_t uptimeMS(void) {
    return (uint64_t)(NSProcessInfo.processInfo.systemUptime * 1000);
}

// Display links retain their target. The intermediary must not keep a closed
// workspace, its IME session or a detached Metal view alive.
@interface HGFrameTarget : NSObject
@property(nonatomic, weak) HGInputView *view;
@end

@implementation HGFrameTarget
- (void)step:(CADisplayLink *)link {
    HGInputView *view = self.view;
    if (!view.window || link != view.motionDisplay) {
        [link invalidate];
        return;
    }
    [view advanceMotion];
    if (hg_query(view.handle, HGMotionActive) != 1) {
        [link invalidate];
        view.motionDisplay = nil;
    }
    [view paint];
}
@end

@implementation HGInputView (Motion)
- (void)advanceMotion {
    BOOL enabled = self.window.visible && !self.hiddenOrHasHiddenAncestor &&
                   !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    hg_motion_clock(self.handle, uptimeMS(), enabled);
}

- (void)stopMotion {
    [self.motionDisplay invalidate];
    self.motionDisplay = nil;
    [self.dragTimer invalidate];
    self.dragTimer = nil;
}

- (void)scheduleMotion {
    if (!self.window || !self.handle) { [self stopMotion]; return; }
    if (hg_query(self.handle, HGMotionActive) != 1) {
        [self.motionDisplay invalidate];
        self.motionDisplay = nil;
    } else if (!self.motionDisplay) {
        HGFrameTarget *target = [HGFrameTarget new];
        target.view = self;
        self.motionDisplay = [self displayLinkWithTarget:target selector:@selector(step:)];
        [self.motionDisplay addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (hg_query(self.handle, HGDragStatus) != 3) {
        [self.dragTimer invalidate];
        self.dragTimer = nil;
    } else if (!self.dragTimer) {
        __weak HGInputView *weak = self;
        self.dragTimer = [NSTimer timerWithTimeInterval:1.0 / 30.0 repeats:YES block:^(NSTimer *timer) {
            HGInputView *view = weak;
            if (!view.window || view.dragTimer != timer) { [timer invalidate]; return; }
            [view send:(HGEvent){.op = HGDragTick, .c = uptimeMS()} text:nil];
        }];
        [NSRunLoop.mainRunLoop addTimer:self.dragTimer forMode:NSRunLoopCommonModes];
    }
}

- (void)flagsChanged:(NSEvent *)event {
    uint64_t drag = hg_query(self.handle, HGDragStatus);
    if (drag != 2 && drag != 3) { [super flagsChanged:event]; return; }
    HGPointerModifiers flags = ((event.modifierFlags & NSEventModifierFlagOption) ? HGPointerOption : 0) |
                       ((event.modifierFlags & NSEventModifierFlagControl) ? HGPointerControl : 0);
    [self send:(HGEvent){.op = HGDragTick, .a = HGDragModifiersChanged, .b = flags, .c = uptimeMS()} text:nil];
}
@end
