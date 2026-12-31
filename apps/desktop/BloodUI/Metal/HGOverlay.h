#pragma once
#include "../ui_clips.h"

// TextRun.align bit 7 is ui.engine.RUN_OVERLAY in Blood UI 0.0.27.
enum { HGRunOverlay = 1u << 7 };
typedef enum { HGQuad, HGImage, HGText } HGPrimitive;
typedef struct {
    uint32_t band;
    HGPrimitive previous;
} HGOverlay;

// Metal draws quads, images, then glyphs in each band. A later panel must
// cover earlier labels even when both belong to the floating layer.
static inline uint32_t HGOverlayFlags(HGOverlay *overlay, HGPrimitive next) {
    bool afterText = overlay->previous == HGText && next != HGText;
    bool afterImage = overlay->previous == HGImage && next == HGQuad;
    if ((afterText || afterImage) && overlay->band < UI_MAX_DRAW_BAND) ++overlay->band;
    overlay->previous = next;
    return UI_FLAG_OVERLAY | (overlay->band << UI_FLAG_DRAW_BAND_SHIFT);
}
