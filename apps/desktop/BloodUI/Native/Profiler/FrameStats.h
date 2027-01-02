#pragma once
#import "LiveFrames.h"

// Separate from the layer so that outstanding Metal handlers keep only
// their original observation period alive, even after a reset or window close.
@interface HGFrameStats : NSObject
- (instancetype)initAt:(double)now;
- (void)observeDrawable:(id<MTLDrawable>)drawable buffer:(id<MTLCommandBuffer>)buffer;
- (void)recordRender:(double)milliseconds submitted:(BOOL)submitted;
- (HGLiveFrameSample)takeAt:(double)now;
@end
