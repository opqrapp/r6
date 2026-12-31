#import "../../Resources/DeskUICursor.h"
#import <objc/runtime.h>

// Blood's Mac host returns an autoreleased window for this handle.
extern void *blood_mac_nswindow(uint64_t host);

typedef NS_ENUM(uint32_t, GalleryCursor) {
    GallerySystem, GalleryArrow, GalleryClick, GalleryText,
    GalleryResize, GalleryOpenHand, GalleryClosedHand
};

static NSCursor *galleryPointer(GalleryCursor kind) {
    switch (kind) {
        case GalleryArrow: return NSCursor.arrowCursor;
        case GalleryClick: return NSCursor.pointingHandCursor;
        case GalleryText: return NSCursor.IBeamCursor;
        case GalleryResize: return NSCursor.resizeLeftRightCursor;
        case GalleryOpenHand: return NSCursor.openHandCursor;
        case GalleryClosedHand: return NSCursor.closedHandCursor;
        case GallerySystem: return nil;
    }
    return nil;
}

void deskui_gallery_cursor(uint64_t host, GalleryCursor kind) {
    @autoreleasepool {
        static char owner;
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        if (!window) return;
        NSCursor *prior = objc_getAssociatedObject(window, &owner);
        NSCursor *system = galleryPointer(kind);
        if (!system && !prior) return;
        NSCursor *next = system ? DeskUICursor(system) : nil;
        if (next == system) next = nil;
        if (next == prior && (!prior || NSCursor.currentCursor == prior)) return;

        NSView *view = window.contentView;
        BOOL inside = DeskUIPointerInside(view);
        if (inside && next) {
            [next set];
        } else if (prior && NSCursor.currentCursor == prior && inside) {
            [NSCursor.arrowCursor set];
            [window invalidateCursorRectsForView:view];
        }
        objc_setAssociatedObject(window, &owner, inside ? next : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
