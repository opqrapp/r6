#import "HGPictures.h"
#import "../ui_clips.h"
#import <CoreGraphics/CoreGraphics.h>

extern CGImageRef dp_thumbnail(uint64_t document, uint64_t key) CF_RETURNS_RETAINED;

// A canvas never holds more than 24 images or 32 MiB of RGBA data. Only
// those visible in the last frame survive, including across document changes.
enum { MaxPictures = 24, MaxStorage = 32 * 1024 * 1024, MaxPlacements = 512 };
typedef struct {
    uint64_t document, key;
    uint32_t texture, bytes;
    bool visible;
} Picture;

static NSData *rgba(CGImageRef image, size_t width, size_t height) {
    NSMutableData *data = [NSMutableData dataWithLength:width * height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, width, height, 8, width * 4,
        space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    CGContextRelease(context);
    // The Metal image shader accepts straight alpha and premultiplies in linear sRGB.
    uint8_t *pixels = data.mutableBytes;
    for (size_t i = 0; i < data.length; i += 4) {
        unsigned a = pixels[i + 3];
        if (!a || a == 255) continue;
        for (size_t c = i; c < i + 3; ++c) {
            unsigned component = (pixels[c] * 255u + a / 2) / a;
            pixels[c] = (uint8_t)MIN(component, 255u);
        }
    }
    return data;
}

@implementation HGPictures {
    UiMetal *_renderer;
    Picture _slots[MaxPictures];
    size_t _bytes;
}

- (instancetype)initWithRenderer:(UiMetal *)renderer {
    self = [super init];
    if (self) {
        _renderer = renderer;
        _instances = [NSMutableData data];
    }
    return self;
}

- (void)begin {
    _instances.length = 0;
    for (size_t i = 0; i < MaxPictures; ++i) _slots[i].visible = false;
}

- (void)trim {
    for (size_t i = 0; i < MaxPictures; ++i) {
        Picture *slot = &_slots[i];
        if (!slot->key || slot->visible) continue;
        if (slot->texture) ui_metal_release_image(_renderer, slot->texture);
        _bytes -= slot->bytes;
        *slot = (Picture){0};
    }
}

- (uint32_t)textureFor:(uint64_t)document key:(uint64_t)key {
    size_t candidate = MaxPictures;
    for (size_t i = 0; i < MaxPictures; ++i) {
        Picture *slot = &_slots[i];
        if (slot->key == key && slot->document == document) {
            slot->visible = true;
            return slot->texture;
        }
        if (!slot->visible && (candidate == MaxPictures || !slot->key)) candidate = i;
    }
    if (candidate == MaxPictures) return 0;
    if (_slots[candidate].key) [self trim];
    Picture *slot = &_slots[candidate];
    *slot = (Picture){.document = document, .key = key, .visible = true};
    CGImageRef image = dp_thumbnail(document, key);
    if (!image) return 0;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (!w || !h || w > 960 || h > 960) { CGImageRelease(image); return 0; }
    if (w * h * 4 > MaxStorage - _bytes) [self trim];
    if (w * h * 4 > MaxStorage - _bytes) { CGImageRelease(image); *slot = (Picture){0}; return 0; }
    NSData *data = rgba(image, w, h);
    CGImageRelease(image);
    if (!data) return 0;
    slot->texture = ui_metal_upload_image(_renderer, 0, data.bytes, data.length, (uint32_t)w, (uint32_t)h);
    if (slot->texture) {
        slot->bytes = (uint32_t)data.length;
        _bytes += slot->bytes;
    }
    return slot->texture;
}

- (void)appendDocument:(uint64_t)document key:(uint64_t)key rect:(blood_f32x4)rect clip:(blood_f32x4)clip opacity:(double)opacity floating:(BOOL)floating {
    if (!key || _instances.length >= MaxPlacements * sizeof(ImageInst)) return;
    @autoreleasepool {
        uint32_t texture = [self textureFor:document key:key];
        if (!texture) return;
        ImageInst instance = {
            .flags = floating ? 1u << UI_FLAG_DRAW_BAND_SHIFT : 0,
            .image = texture, .rect = rect, .clip = clip, .uv = {0, 0, 1, 1}, .tint = {1, 1, 1, (float)opacity}
        };
        [_instances appendBytes:&instance length:sizeof(instance)];
    }
}
@end
