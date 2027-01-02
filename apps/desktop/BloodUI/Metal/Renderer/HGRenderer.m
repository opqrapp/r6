#import "HGRenderer.h"
#import "CaptionFaces.h"
#import "../HGFontSmoothing.h"
#import "LiveFrames.h"
#include "HGMetalObserved.inc"

// Blood's public API accepts only names and paths. Use its descriptor setter
// so a matrix-bearing face gets the same ownership and cache invalidation.
bool HGRegisterItalicFace(UiMetal *renderer, uint8_t slot, NSString *name) {
    if (!renderer || slot < FACE_USER) return false;
    CTFontDescriptorRef descriptor = HGCreateItalicDescriptor(name);
    if (!descriptor) return false;
    replace_face(renderer, slot, descriptor);
    return true;
}
