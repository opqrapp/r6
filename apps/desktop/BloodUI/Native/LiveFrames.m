#import "Profiler/FrameStats.h"
#import <QuartzCore/CABase.h>
#import <math.h>

typedef struct {
    BOOL active;
    uint64_t submissions, presentations, drops, completions;
    double renderTotal, peak, gpuTotal;
} HGFrameInterval;

@implementation HGFrameStats {
    double _since;
    HGFrameInterval _interval;
}

- (instancetype)initAt:(double)now {
    if ((self = [super init])) _since = now;
    return self;
}

- (void)observeDrawable:(id<MTLDrawable>)drawable buffer:(id<MTLCommandBuffer>)buffer {
    // Do not retain the drawable, command buffer, renderer or layer.
    [drawable addPresentedHandler:^(id<MTLDrawable> done) {
        double time = done.presentedTime;
        @synchronized (self) {
            self->_interval.active = YES;
            if (time > 0 && isfinite(time)) self->_interval.presentations++;
            else if (time == 0) self->_interval.drops++;
        }
    }];
    [buffer addCompletedHandler:^(id<MTLCommandBuffer> done) {
        BOOL success = done.status == MTLCommandBufferStatusCompleted;
        double start = success ? done.GPUStartTime : 0;
        double end = success ? done.GPUEndTime : 0;
        @synchronized (self) {
            self->_interval.active = YES;
            if (start > 0 && end > start && isfinite(end)) {
                self->_interval.gpuTotal += (end - start) * 1000;
                self->_interval.completions++;
            }
        }
    }];
}

- (void)recordRender:(double)milliseconds submitted:(BOOL)submitted {
    @synchronized (self) {
        _interval.active = YES;
        if (!submitted || !isfinite(milliseconds) || milliseconds < 0) return;
        _interval.submissions++;
        _interval.renderTotal += milliseconds;
        _interval.peak = fmax(_interval.peak, milliseconds);
    }
}

// Asynchronous results count once in the interval that receives them.
// A submission without a presentation callback is not evidence of a drop.
- (HGLiveFrameSample)takeAt:(double)now {
    HGFrameInterval interval;
    double elapsed;
    @synchronized (self) {
        elapsed = now - _since;
        _since = now;
        interval = _interval;
        _interval = (HGFrameInterval){0};
    }
    HGLiveFrameSample result = {
        .metal = -1, .fps = -1, .render = -1, .peak = -1, .gpu = -1,
        .submissions = interval.submissions, .completions = interval.completions,
        .idle = !interval.active
    };
    if (elapsed > 0 && (interval.presentations || interval.drops)) {
        result.fps = interval.presentations / elapsed;
    }
    if (interval.submissions) {
        result.render = interval.renderTotal / interval.submissions;
        result.peak = interval.peak;
    }
    if (interval.completions) result.gpu = interval.gpuTotal / interval.completions;
    return result;
}
@end

void HGMergeFrameSample(HGLiveFrameSample *total, HGLiveFrameSample frame) {
    if (frame.fps >= 0) total->fps = fmax(0, total->fps) + frame.fps;
    if (frame.submissions) {
        double sum = total->render * total->submissions + frame.render * frame.submissions;
        total->submissions += frame.submissions;
        total->render = sum / total->submissions;
        total->peak = fmax(total->peak, frame.peak);
    }
    if (frame.completions) {
        double sum = total->gpu * total->completions + frame.gpu * frame.completions;
        total->completions += frame.completions;
        total->gpu = sum / total->completions;
    }
}

@implementation HGLiveLayer {
    HGFrameStats *_stats;
    double _start;
}

- (void)resetSamples {
    _start = 0;
    _stats = [[HGFrameStats alloc] initAt:CACurrentMediaTime()];
}

- (void)beginFrame {
    if (!_stats) [self resetSamples];
    _start = CACurrentMediaTime();
}

- (void)observeDrawable:(id<MTLDrawable>)drawable buffer:(id<MTLCommandBuffer>)buffer {
    if (_start > 0) [_stats observeDrawable:drawable buffer:buffer];
}

- (void)endFrame:(BOOL)submitted {
    if (!_start) return;
    double elapsed = CACurrentMediaTime() - _start;
    _start = 0;
    [_stats recordRender:elapsed * 1000 submitted:submitted];
}

- (HGLiveFrameSample)takeSample {
    if (!_stats) [self resetSamples];
    HGLiveFrameSample sample = [_stats takeAt:CACurrentMediaTime()];
    id<MTLDevice> device = self.device;
    if (device) sample.metal = device.currentAllocatedSize;
    return sample;
}
@end

void HGObserveFrame(CAMetalLayer *layer, id<MTLDrawable> drawable, id<MTLCommandBuffer> buffer) {
    if ([layer isKindOfClass:HGLiveLayer.class]) {
        [(HGLiveLayer *)layer observeDrawable:drawable buffer:buffer];
    }
}
