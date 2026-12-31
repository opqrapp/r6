#import <QuartzCore/QuartzCore.h>
#import "TabPreview.h"
#import "../Metal/HGCanvas.h"

static NSScreen *screenAt(NSPoint point, NSScreen *fallback) {
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(point, screen.frame)) return screen;
    }
    return fallback;
}

// Match the cursor to the actual tab. Keep the original drop strip exposed
// if a newly detached window would otherwise cover it entirely.
void positionTabWindow(HGInputView *view, NSPoint point, HGInputView *source) {
    NSWindow *window = view.window;
    NSScreen *screen = screenAt(point, window.screen);
    if (!window || !screen || window.styleMask & NSWindowStyleMaskFullScreen) return;
    double tab[8] = {0};
    if (!hg_tab_bounds(view.handle, hg_query(view.handle, HGCurrentTab), tab, 8)) return;
    NSRect frame = window.frame;
    NSRect area = screen.visibleFrame;
    frame.size.width = MIN(frame.size.width, NSWidth(area));
    frame.size.height = MIN(frame.size.height, NSHeight(area));
    frame.origin.x = MAX(NSMinX(area), MIN(point.x - tab[2], NSMaxX(area) - frame.size.width));
    frame.origin.y = MAX(NSMinY(area), MIN(point.y + tab[3], NSMaxY(area)) - frame.size.height);
    if (source && source != view) {
        NSRect strip = NSMakeRect(0, 0, NSWidth(source.bounds), 40);
        double row[8] = {0};
        if (hg_tab_bounds(source.handle, hg_query(source.handle, HGCurrentTab), row, 8))
            strip = NSMakeRect(row[4], row[5], row[6], row[7]);
        strip = [source.window convertRectToScreen:[source convertRect:strip toView:nil]];
        CGFloat available = NSMinY(strip) - NSMinY(area);
        if (NSContainsRect(frame, NSInsetRect(strip, 48, 0)) && available >= window.contentMinSize.height) {
            frame.size.height = MIN(frame.size.height, available);
            frame.origin.y = NSMinY(strip) - frame.size.height;
        }
    }
    [window setFrame:frame display:YES];
}

@implementation HGTabPreview {
    NSPanel *_panel;
    HGCanvas *_canvas;
    CAMetalLayer *_metal;
}

- (BOOL)prepareTab:(uint64_t)tab from:(HGInputView *)source {
    double bounds[8];
    if (!hg_tab_bounds(source.handle, tab, bounds, 8)) return NO;
    NSRect frame = NSMakeRect(0, 0, bounds[0], bounds[1]);
    _panel = [[NSPanel alloc] initWithContentRect:frame
                                     styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                       backing:NSBackingStoreBuffered defer:NO];
    _panel.ignoresMouseEvents = YES;
    _panel.level = NSFloatingWindowLevel;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.collectionBehavior = NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorFullScreenAuxiliary;
    _panel.appearance = source.window.appearance;
    _metal = [CAMetalLayer layer];
    _metal.frame = frame;
    _metal.contentsScale = source.window.backingScaleFactor;
    _canvas = [[HGCanvas alloc] initWithLayer:_metal];
    if (!_canvas) return NO;
    _metal.cornerRadius = 12;
    _metal.masksToBounds = YES;
    NSView *view = [[NSView alloc] initWithFrame:frame];
    view.layer = _metal;
    view.wantsLayer = YES;
    _panel.contentView = view;
    return YES;
}

- (void)showTab:(uint64_t)tab from:(HGInputView *)source at:(NSPoint)point {
    if (!_canvas && ![self prepareTab:tab from:source]) return;
    NSSize size = _panel.frame.size;
    NSPoint top = NSMakePoint(point.x - size.width * 0.5, point.y + 15);
    NSScreen *screen = screenAt(point, source.window.screen);
    if (screen) {
        NSRect area = screen.visibleFrame;
        top.x = MAX(NSMinX(area), MIN(top.x, NSMaxX(area) - size.width));
        top.y = MIN(NSMaxY(area), MAX(top.y, NSMinY(area) + size.height));
    }
    [_panel setFrameTopLeftPoint:top];
    BOOL reveal = !_panel.visible;
    if (!reveal && _metal.contentsScale == _panel.backingScaleFactor) return;
    if (reveal) [_panel orderFront:nil];
    _metal.contentsScale = _panel.backingScaleFactor;
    if (!hg_tab_render(source.handle, tab, (uintptr_t)(__bridge void *)_canvas)) {
        [self hide];
        return;
    }
    if (!reveal || !hg_query(source.handle, HGMotionEnabled) || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    CABasicAnimation *expand = [CABasicAnimation animationWithKeyPath:@"transform"];
    CATransform3D shift = CATransform3DMakeTranslation(0, (size.height - 32) * 0.5, 0);
    expand.fromValue = [NSValue valueWithCATransform3D:CATransform3DScale(shift, 0.75, 32 / size.height, 1)];
    expand.duration = 0.13;
    expand.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [_metal addAnimation:expand forKey:@"expand"];
}

- (void)hide {
    [_panel orderOut:nil];
}
@end
