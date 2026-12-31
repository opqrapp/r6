#import "../../Resources/DeskUIIconMask.h"

uint64_t deskui_gallery_icon_rgba(const uint8_t *bytes, size_t count, uint32_t rgb, uint8_t *out, size_t capacity) {
    if (!bytes || count == 0 || count > 64) return 0;
    @autoreleasepool {
        NSString *name = [[NSString alloc] initWithBytes:bytes length:count encoding:NSASCIIStringEncoding];
        return name ? DeskUIIconMask(name, rgb, out, capacity) : 0;
    }
}
