#pragma once
#import "outline.h"

// The panel may release focus between key-down and the first repeat, even
// when the user closes the recorder with a pointer or a scroll gesture.
enum { HGShortcutFocus = 88 };
typedef struct {
    uint16_t code;
    uint64_t focus;
} HGShortcutPress;

static inline bool shortcutRepeat(HGShortcutPress *held, uint16_t code, bool repeating, uint64_t handle) {
    if (!repeating) {
        *held = (HGShortcutPress){code, hg_query(handle, HGShortcutFocus)};
        return false;
    }
    return held->focus && held->code == code && held->focus != hg_query(handle, HGShortcutFocus);
}
