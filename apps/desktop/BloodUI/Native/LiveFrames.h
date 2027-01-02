#pragma once

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

// Device allocation in bytes, presentations per second, other timings in ms.
// A missing value is -1. No frame activity is distinct from a failed frame.
typedef struct {
    double metal, fps, render, peak, gpu;
    BOOL idle;
} HGLiveFrameSample;

@interface HGLiveLayer : CAMetalLayer
// Main thread. Bracket only document renders, never telemetry or blink repaints.
- (void)beginFrame;
- (void)endFrame:(BOOL)submitted;
- (HGLiveFrameSample)takeSample;
- (void)resetSamples;
@end

void HGObserveFrame(CAMetalLayer *layer, id<MTLDrawable> drawable, id<MTLCommandBuffer> buffer);
