#ifdef R6_BLOOD_UNIT
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

// The test host only measures and records a single caption, without a GPU.
static _Thread_local uint64_t ink = UINT64_MAX;

double hg_os_label_width(uint64_t canvas, double size, uint64_t face, const uint8_t *bytes, size_t count) {
    return 36.0;
}

void hg_os_text(uint64_t canvas, double x, double y, double width, double size, uint64_t rgb,
                double opacity, bool body, bool center, uint64_t face, bool floating, bool previewItalic,
                const uint8_t *bytes, size_t count) {
    if (count && opacity == 1.0 && center && !previewItalic) ink = rgb;
}

uint64_t hg_take_caption_ink(void) {
    uint64_t result = ink;
    ink = UINT64_MAX;
    return result;
}
#endif
