#import "Profiler/FrameStats.h"
#import <assert.h>
#import <math.h>

// Test the actual observation handlers without creating a Metal device,
// drawable pool, window, display link or application.
@interface HGTestFrame : NSObject
@property MTLCommandBufferStatus status;
@property double presentedTime, GPUStartTime, GPUEndTime;
@property (copy) MTLDrawablePresentedHandler presented;
@property (copy) MTLCommandBufferHandler completed;
@end

@implementation HGTestFrame
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)block { self.presented = block; }
- (void)addCompletedHandler:(MTLCommandBufferHandler)block { self.completed = block; }
@end

static HGTestFrame *observe(HGFrameStats *stats) {
    HGTestFrame *frame = [HGTestFrame new];
    frame.status = MTLCommandBufferStatusCompleted;
    [stats observeDrawable:(id<MTLDrawable>)frame buffer:(id<MTLCommandBuffer>)frame];
    assert(frame.presented && frame.completed);
    return frame;
}

static void finish(HGTestFrame *frame, double shown, double start, double end) {
    frame.GPUStartTime = start;
    frame.GPUEndTime = end;
    frame.presentedTime = shown;
    frame.completed((id<MTLCommandBuffer>)frame);
    frame.presented((id<MTLDrawable>)frame);
}

void testLiveFrames(void) {
    HGFrameStats *stats = [[HGFrameStats alloc] initAt:100];
    HGLiveFrameSample sample = [stats takeAt:101];
    assert(sample.idle && sample.fps == -1 && sample.render == -1 && sample.gpu == -1);
    [stats recordRender:8 submitted:NO];
    sample = [stats takeAt:102];
    assert(!sample.idle && sample.render == -1 && sample.peak == -1 && sample.fps == -1);

    [stats recordRender:4 submitted:YES];
    [stats recordRender:7 submitted:YES];
    [stats recordRender:1 submitted:YES];
    [stats recordRender:10 submitted:NO];
    finish(observe(stats), 102.1, 102, 102.002);
    finish(observe(stats), 102.3, 102.1, 102.104);
    finish(observe(stats), 0, 0, 0);
    sample = [stats takeAt:102.5];
    assert(!sample.idle && sample.fps == 4 && sample.render == 4 && sample.peak == 7);
    assert(fabs(sample.gpu - 3) < 0.000001);

    HGLiveFrameSample total = {.fps = -1, .render = -1, .gpu = -1, .peak = -1};
    HGMergeFrameSample(&total, sample);
    HGMergeFrameSample(&total, (HGLiveFrameSample){
        .fps = 12, .render = 8, .peak = 8, .gpu = 6, .submissions = 1, .completions = 1
    });
    assert(total.fps == 16 && total.render == 5 && total.peak == 8);
    assert(fabs(total.gpu - 4) < 0.000001);

    HGTestFrame *error = observe(stats);
    error.status = MTLCommandBufferStatusError;
    finish(error, 0, 102.6, 102.7);
    sample = [stats takeAt:103.5];
    assert(!sample.idle && sample.gpu == -1 && sample.fps == 0);

    HGMergeFrameSample(&total, sample);
    assert(total.fps == 16 && total.render == 5 && fabs(total.gpu - 4) < 0.000001);

    HGTestFrame *late = observe(stats);
    [stats recordRender:5 submitted:YES];
    sample = [stats takeAt:104.5];
    assert(!sample.idle && sample.render == 5 && sample.fps == -1 && sample.gpu == -1);
    finish(late, 104.6, 104.5, 104.4);
    sample = [stats takeAt:105.5];
    assert(sample.fps == 1 && sample.render == -1 && sample.gpu == -1);
    assert([stats takeAt:106.5].idle);

    // A reset replaces the stats object. A late handler can still finish
    // safely without injecting a frame into the new observation period.
    HGTestFrame *retired = observe(stats);
    stats = [[HGFrameStats alloc] initAt:107];
    finish(retired, 107.2, 107.1, 107.101);
    assert([stats takeAt:108].idle);
}
