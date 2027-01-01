#import "TextScrollHost.h"
#import "outline.h"

// The clip view owns scrolling. Desk UI owns geometry, hit testing and animation.
@interface HGTextScrollHost : NSView {
    __weak NSScrollView *_scroll;
    uint64_t _handle;
    NSPoint _pointer;
    CGFloat _offset;
    NSRect _thumb;
    NSColorSpace *_linearRGB;
    NSColor *_ink;
    BOOL _scheduled;
}
- (instancetype)initWithScroll:(NSScrollView *)scroll;
@end

@implementation HGTextScrollHost
- (instancetype)initWithScroll:(NSScrollView *)scroll {
    self = [super initWithFrame:scroll.contentView.frame];
    if (!self) return nil;
    _handle = hg_scroll_open();
    if (!_handle) return nil;
    CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
    _linearRGB = [[NSColorSpace alloc] initWithCGColorSpace:rgb];
    CGColorSpaceRelease(rgb);
    _scroll = scroll;
    _pointer = NSMakePoint(-1, -1);
    _offset = NSMinY(scroll.contentView.bounds);

    NSTrackingAreaOptions options = NSTrackingActiveInActiveApp | NSTrackingInVisibleRect |
        NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingEnabledDuringMouseDrag;
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil]];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSClipView *clip = scroll.contentView;
    clip.postsBoundsChangedNotifications = YES;
    [center addObserver:self selector:@selector(geometryChanged:) name:NSViewBoundsDidChangeNotification object:clip];
    for (NSView *view in @[clip, scroll.documentView]) {
        view.postsFrameChangedNotifications = YES;
        [center addObserver:self selector:@selector(geometryChanged:) name:NSViewFrameDidChangeNotification object:view];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_handle) hg_scroll_close(_handle);
}

- (BOOL)isFlipped { return YES; }

- (void)refresh {
    NSScrollView *scroll = _scroll;
    if (!scroll || !self.window) return;
    NSRect viewport = scroll.contentView.bounds;
    CGFloat offset = NSMinY(viewport);
    NSAppearanceName appearance = [self.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    double out[8] = {};
    BOOL pending = hg_scroll_frame(_handle, NSWidth(viewport), NSHeight(viewport),
        NSHeight(scroll.documentView.frame), offset, _pointer.x, _pointer.y, offset != _offset,
        [appearance isEqualToString:NSAppearanceNameDarkAqua], workspace.accessibilityDisplayShouldIncreaseContrast,
        workspace.accessibilityDisplayShouldReduceMotion, clock_gettime_nsec_np(CLOCK_MONOTONIC),
        out, sizeof(out) / sizeof(out[0]));
    _offset = offset;
    NSRect thumb = out[7] > 0 ? NSMakeRect(out[0], out[1], out[2], out[3]) : NSZeroRect;
    NSColor *ink = NSIsEmptyRect(thumb) ? nil :
        [NSColor colorWithColorSpace:_linearRGB components:&out[4] count:4];
    if (!NSEqualRects(_thumb, thumb) || (ink && ![ink isEqual:_ink])) {
        [self setNeedsDisplayInRect:NSUnionRect(_thumb, thumb)];
        _thumb = thumb;
        _ink = ink;
    }
    if (!pending || _scheduled) return;
    _scheduled = YES;
    __weak HGTextScrollHost *weakHost = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 60), dispatch_get_main_queue(), ^{
        HGTextScrollHost *host = weakHost;
        if (!host) return;
        host->_scheduled = NO;
        [host refresh];
    });
}

- (void)geometryChanged:(NSNotification *)notification {
    (void)notification;
    self.frame = _scroll.contentView.frame;
    [self refresh];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (!self.window) {
        _pointer = NSMakePoint(-1, -1);
        if (_handle) hg_scroll_release(_handle);
        return;
    }
    [self refresh];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self refresh];
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!NSIntersectsRect(_thumb, dirtyRect)) return;
    [_ink setFill];
    CGFloat radius = NSWidth(_thumb) / 2;
    [[NSBezierPath bezierPathWithRoundedRect:_thumb xRadius:radius yRadius:radius] fill];
}

- (NSView *)hitTest:(NSPoint)point {
    NSPoint local = [self convertPoint:point fromView:self.superview];
    return hg_scroll_hit(_handle, local.x, local.y) ? self : nil;
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    _pointer = NSPointInRect(local, self.bounds) ? local : NSMakePoint(-1, -1);
    [self refresh];
}

- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    _pointer = NSMakePoint(-1, -1);
    [self refresh];
}

- (void)mouseDown:(NSEvent *)event {
    _pointer = [self convertPoint:event.locationInWindow fromView:nil];
    if (hg_scroll_press(_handle, _pointer.x, _pointer.y)) [self refresh];
}

- (void)mouseDragged:(NSEvent *)event {
    _pointer = [self convertPoint:event.locationInWindow fromView:nil];
    double offset = hg_scroll_drag(_handle, _pointer.y);
    if (offset < 0) return;
    NSScrollView *scroll = _scroll;
    NSClipView *clip = scroll.contentView;
    [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds), offset)];
    [scroll reflectScrolledClipView:clip];
}

- (void)mouseUp:(NSEvent *)event {
    hg_scroll_release(_handle);
    [self mouseMoved:event];
}

- (void)scrollWheel:(NSEvent *)event { [_scroll scrollWheel:event]; }
@end

void HGInstallTextScrollHost(NSScrollView *scroll) {
    NSCAssert(scroll.documentView.isFlipped, @"Text scroll offsets start at the top");
    HGTextScrollHost *host = [[HGTextScrollHost alloc] initWithScroll:scroll];
    scroll.hasVerticalScroller = !host;
    if (host) [scroll addSubview:host positioned:NSWindowAbove relativeTo:scroll.contentView];
}
