#ifdef R6_BLOOD_UNIT
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>

// Record the last headless submission without creating a window or a GPU.
static _Thread_local uint64_t ink = UINT64_MAX;
static _Thread_local uint64_t bars;
static _Thread_local uint8_t captions[256][128];
static _Thread_local size_t recorded;

void hg_os_begin(uint64_t canvas, double width, double height, const uint8_t *family, size_t count) {
    recorded = bars = 0;
    ink = UINT64_MAX;
}

void hg_os_clip(uint64_t canvas, double x, double y, double width, double height) {}
void hg_os_quad(uint64_t canvas, const void *instances, size_t count, bool floating) {}
void hg_os_symbol(uint64_t canvas, double x, double y, double side, uint64_t rgb, double opacity,
                  bool floating, const uint8_t *name, size_t count) {}
void hg_os_image(uint64_t canvas, uint64_t doc, uint64_t key, double x, double y, double w, double h,
                 double opacity, bool floating) {}

void hg_os_fill(uint64_t canvas, double x, double y, double width, double height, double radius,
                uint64_t rgb, double opacity, bool body, bool floating) {
    if (floating && radius == 0.75 && width > 0 && height > 0 && opacity > 0) bars++;
}

bool hg_os_present(uint64_t canvas) { return canvas == 1 && recorded > 0; }
uint64_t hg_live_bars(void) { return bars; }

bool hg_live_contains(const uint8_t *bytes, size_t count) {
    if (!count || count >= sizeof(captions[0])) return false;
    for (size_t i = 0; i < recorded; ++i) {
        if (captions[i][0] == count && !memcmp(captions[i] + 1, bytes, count)) return true;
    }
    return false;
}

double hg_os_label_width(uint64_t canvas, double size, uint64_t face, const uint8_t *bytes, size_t count) {
    return 36.0;
}

void hg_os_text(uint64_t canvas, double x, double y, double width, double size, uint64_t rgb,
                double opacity, bool body, bool center, uint64_t face, bool floating, bool previewItalic,
                const uint8_t *bytes, size_t count) {
    if (count && opacity == 1.0 && center && !previewItalic) ink = rgb;
    if (count && count < sizeof(captions[0]) && recorded < sizeof(captions) / sizeof(captions[0])) {
        captions[recorded][0] = (uint8_t)count;
        memcpy(captions[recorded++] + 1, bytes, count);
    }
}

uint64_t hg_take_caption_ink(void) {
    uint64_t result = ink;
    ink = UINT64_MAX;
    return result;
}
#endif
