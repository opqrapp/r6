#pragma once

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

// Device allocation in bytes, presentations per second, other timings in ms.
// A missing value is -1. No frame activity is distinct from a failed frame.
typedef struct {
    double metal, fps, render, peak, gpu;
    uint64_t submissions, completions;
    BOOL idle;
} HGLiveFrameSample;

// Combine a single tick across visible document windows.
void HGMergeFrameSample(HGLiveFrameSample *total, HGLiveFrameSample frame);
void HGRecordProfilerFrames(double time, HGLiveFrameSample frame);

@interface HGLiveLayer : CAMetalLayer
// Main thread. Bracket only document renders, never telemetry or blink repaints.
- (void)beginFrame;
- (void)endFrame:(BOOL)submitted;
- (HGLiveFrameSample)takeSample;
- (void)resetSamples;
@end

void HGObserveFrame(CAMetalLayer *layer, id<MTLDrawable> drawable, id<MTLCommandBuffer> buffer);
