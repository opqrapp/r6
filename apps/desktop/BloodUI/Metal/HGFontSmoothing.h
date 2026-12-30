#pragma once

#import <CoreGraphics/CoreGraphics.h>

// Included only when compiling Blood's macOS glyph atlas. Its grayscale
// rasterizer opts out of the smoothing AppKit uses for system text. Enable
// the same CoreGraphics setting without changing glyph advances or the
// downloaded renderer. Color glyphs use a separate bitmap path.
static inline void HGEnableFontSmoothing(CGContextRef context, bool enabled) {
    (void)enabled;
    CGContextSetAllowsFontSmoothing(context, true);
    CGContextSetShouldSmoothFonts(context, true);
}

#define CGContextSetAllowsFontSmoothing HGEnableFontSmoothing
