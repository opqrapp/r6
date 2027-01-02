#ifdef R6_DESKTOP_BACKEND
#import <CoreGraphics/CoreGraphics.h>
#import "outline.h"
#import "StoreCodes.h"
#import "Diagnostics.h"

extern CGImageRef dp_feedback_thumbnail(uint64_t key) CF_RETURNS_RETAINED;
extern CGImageRef dp_account_image(uint64_t key);

// Owned by the AppKit thread. Worker tasks receive a serialized snapshot.
uint64_t dp_backend_handle(void) {
    static uint64_t handle;
    if (!handle) handle = r6_backend_new();
    return handle;
}

uint64_t dp_service(HGStoreOp op, uint64_t document, uint64_t argument, const uint8_t *data, size_t size) {
    if (size && !data) return 0;
    uint64_t result = r6_backend_call(dp_backend_handle(), op, document, argument, data, size);
    if (!result) HGRecordStoreFailure(op);
    return result;
}

uint64_t dp_result(uint8_t *bytes, size_t count) {
    return r6_backend_result(dp_backend_handle(), bytes, count);
}

CGImageRef dp_thumbnail(uint64_t document, uint64_t key) {
    if (document == UINT64_MAX) return dp_feedback_thumbnail(key);
    if (document) return (CGImageRef)(uintptr_t)r6_backend_thumbnail(dp_backend_handle(), document, key);
    CGImageRef image = dp_account_image(key);
    return image ? CGImageRetain(image) : NULL;
}

#ifdef R6_RELEASE
uint64_t dp_update_server(uint8_t *out, size_t capacity) { return r6_update_server(out, capacity); }
bool dp_choose_server(uint64_t selection) { return r6_choose_server(dp_backend_handle(), selection); }
#endif
#endif
