#import <AppKit/AppKit.h>

static uint32_t channel(CGFloat value) {
    return (uint32_t)lround(MIN(1.0, MAX(0.0, value)) * 255.0);
}

// Read the application appearance. The gallery window may have its own override.
uint32_t deskui_gallery_dark(void) {
    @autoreleasepool {
        NSAppearance *system = NSApplication.sharedApplication.effectiveAppearance;
        NSAppearanceName name = [system bestMatchFromAppearancesWithNames:
            @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        return [name isEqualToString:NSAppearanceNameDarkAqua];
    }
}

uint32_t deskui_gallery_accent(uint32_t dark) {
    @autoreleasepool {
        NSAppearance *appearance = [NSAppearance appearanceNamed:
            dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        __block uint32_t rgb = 0x007aff;
        [appearance performAsCurrentDrawingAppearance:^{
            NSColor *c = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (c) rgb = (channel(c.redComponent) << 16) | (channel(c.greenComponent) << 8) |
                         channel(c.blueComponent);
        }];
        return rgb;
    }
}

uint32_t deskui_gallery_increase_contrast(void) {
    @autoreleasepool {
        return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    }
}

uint32_t deskui_gallery_reduce_motion(void) {
    @autoreleasepool {
        return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    }
}

uint32_t deskui_gallery_reduce_transparency(void) {
    @autoreleasepool {
        return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency;
    }
}
