#import "PageCodec.h"
#include <arm_neon.h>

// Four UTF-8 lengths, two bits per character. Each key selects the
// necessary bytes from eight leading, eight middle and eight final bytes.
typedef struct {
    uint8x16_t select;
    unsigned count;
} Pick;

static Pick picks[256];

static void preparePicks(void) {
    for (unsigned key = 0; key < 256; ++key) {
        uint8_t indices[16];
        memset(indices, 0x80, sizeof(indices)); // Table lookup zeroes unused lanes.
        unsigned out = 0;
        for (unsigned i = 0; i < 4; ++i) {
            unsigned length = (key >> (i * 2)) & 3;
            indices[out++] = i;
            if (length == 3) indices[out++] = i + 8;
            if (length >= 2) indices[out++] = i + 16;
        }
        picks[key] = (Pick){vld1q_u8(indices), out};
    }
}

static inline uint8_t *emitEight(uint16x8_t c, uint8_t *out) {
    uint16x8_t ascii = vcltq_u16(c, vdupq_n_u16(128));
    uint16x8_t three = vcgeq_u16(c, vdupq_n_u16(2048));
    // Comparison masks are -1 for true. Start at two and adjust either way.
    uint16x8_t len = vsubq_u16(vaddq_u16(vdupq_n_u16(2), ascii), three);
    uint8x8_t weights = {1, 4, 16, 64, 1, 4, 16, 64};
    uint32x2_t keys = vpaddl_u16(vpaddl_u8(vmul_u8(vmovn_u16(len), weights)));

    uint16x8_t mid = vshrq_n_u16(c, 6);
    uint16x8_t lead2 = vorrq_u16(vdupq_n_u16(0xc0), mid);
    uint16x8_t lead3 = vorrq_u16(vdupq_n_u16(0xe0), vshrq_n_u16(c, 12));
    uint16x8_t lead = vbslq_u16(ascii, c, vbslq_u16(three, lead3, lead2));
    uint8x16_t data = vcombine_u8(vmovn_u16(mid), vmovn_u16(c));
    data = vorrq_u8(vandq_u8(data, vdupq_n_u8(63)), vdupq_n_u8(0x80));
    uint8x16x2_t candidates = {{vcombine_u8(vmovn_u16(lead), vget_low_u8(data)),
                               vcombine_u8(vget_high_u8(data), vdup_n_u8(0))}};
    Pick low = picks[keys[0]], high = picks[keys[1]];
    vst1q_u8(out, vqtbl2q_u8(candidates, low.select));
    out += low.count;
    vst1q_u8(out, vqtbl2q_u8(candidates, vaddq_u8(high.select, vdupq_n_u8(4))));
    return out + high.count;
}

NSData *R6PageUTF8(NSString *text) {
    NSUInteger length = text.length;
    __attribute__((objc_precise_lifetime)) NSString *owner = text;
    const unichar *source = CFStringGetCharactersPtr((__bridge CFStringRef)owner);
    if (!source || length < 32 || length > (4 << 20)) return [text dataUsingEncoding:NSUTF8StringEncoding];

    static dispatch_once_t once;
    dispatch_once(&once, ^{ preparePicks(); });
    // Two overlapping 16-byte stores per vector, with a padded final vector.
    uint8_t *bytes = malloc(3 * length + 32);
    if (!bytes) return nil;
    uint8_t *out = bytes;
    for (NSUInteger i = 0; i < length; i += 8) {
        unichar tail[8] = {0};
        NSUInteger remaining = length - i;
        if (remaining < 8) memcpy(tail, source + i, remaining * sizeof(*tail));
        uint16x8_t c = vld1q_u16(remaining < 8 ? tail : source + i);
        // Foundation handles pairs, including ones crossing a vector boundary.
        if (vmaxvq_u16(vceqq_u16(vshrq_n_u16(c, 11), vdupq_n_u16(0x1b)))) {
            free(bytes);
            return [text dataUsingEncoding:NSUTF8StringEncoding];
        }
        out = emitEight(c, out);
        if (remaining < 8) out -= 8 - remaining;
    }
    return [NSData dataWithBytesNoCopy:bytes length:out - bytes freeWhenDone:YES];
}

NSString *R6ExpandASCII(NSString *prefix, const uint8_t *body, size_t length, size_t count) {
    size_t width = prefix.length;
    const size_t limit = 4 << 20;
    if (!count || count > 4096 || length > limit || width > (limit - length) / count) return nil;
    size_t size = width * count + length;
    unichar *buffer = malloc((size + 1) * sizeof(*buffer));
    if (!buffer) return nil;
    [prefix getCharacters:buffer range:NSMakeRange(0, width)];

    // Widen 16 bytes speculatively. Only commit through the first LF, then
    // overwrite subsequent lanes with the prefix and the next suffix.
    const uint8x16_t positions = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16};
    size_t i = 0, offset = width;
    while (length - i >= 16) {
        uint8x16_t raw = vld1q_u8(body + i);
        uint8x16_t lines = vceqq_u8(raw, vdupq_n_u8(10));
        size_t distance = vminvq_u8(vornq_u8(positions, lines));
        vst1q_u16(buffer + offset, vmovl_u8(vget_low_u8(raw)));
        vst1q_u16(buffer + offset + 8, vmovl_high_u8(raw));
        if (distance > 16) {
            i += 16;
            offset += 16;
            continue;
        }
        if (--count == 0) { free(buffer); return nil; }
        i += distance;
        offset += distance;
        // Short prefixes fit in two overlapping, fixed-size copies.
        if (width >= 16 && width <= 32) {
            memcpy(buffer + offset, buffer, 32);
            memcpy(buffer + offset + width - 16, buffer + width - 16, 32);
        } else {
            memcpy(buffer + offset, buffer, width * sizeof(*buffer));
        }
        offset += width;
    }
    for (; i < length; ++i) {
        buffer[offset++] = body[i];
        if (body[i] == '\n') {
            if (--count == 0) { free(buffer); return nil; }
            memcpy(buffer + offset, buffer, width * sizeof(*buffer));
            offset += width;
        }
    }
    if (count != 1 || offset != size) { free(buffer); return nil; }
    return [[NSString alloc] initWithCharactersNoCopy:buffer length:size freeWhenDone:YES];
}
