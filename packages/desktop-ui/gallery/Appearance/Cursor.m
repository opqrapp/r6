#import "../../Resources/DeskUICursor.h"

// Blood's Mac host returns an autoreleased window for this handle.
extern void *blood_mac_nswindow(uint64_t host);

typedef NS_ENUM(uint32_t, GalleryCursor) {
    GalleryArrow = 1, GalleryClick, GalleryText,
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
    }
    return nil;
}

void deskui_gallery_cursor(uint64_t host, GalleryCursor kind) {
    @autoreleasepool {
        NSWindow *window = (__bridge NSWindow *)blood_mac_nswindow(host);
        NSCursor *cursor = galleryPointer(kind);
        if (cursor && cursor != NSCursor.currentCursor && DeskUIPointerInside(window.contentView)) {
            [cursor set];
        }
    }
}
