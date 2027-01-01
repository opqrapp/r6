#import "HGSymbols.h"
#import "../../../../packages/desktop-ui/Resources/DeskUIIconMask.h"
#import <CoreText/CoreText.h>

#import "CaptionFaces.h"

@implementation HGSymbols {
    UiMetal *_renderer;
    NSMutableDictionary<NSString *, NSNumber *> *_textures;
    NSMutableDictionary<NSString *, NSNumber *> *_titles;
    NSMutableSet<NSString *> *_used;
}

- (instancetype)initWithRenderer:(UiMetal *)renderer {
    self = [super init];
    if (self) {
        _renderer = renderer;
        _textures = [NSMutableDictionary dictionary];
        _titles = [NSMutableDictionary dictionary];
        _used = [NSMutableSet set];
    }
    return self;
}

// Only keys in the bundled catalog can allocate a texture. Tint at submission
// so an appearance or focus change can reuse the same coverage.
- (uint32_t)textureFor:(NSString *)name {
    NSNumber *cached = _textures[name];
    if (cached) return cached.unsignedIntValue;
    uint8_t pixels[48 * 48 * 4];
    size_t side = DeskUIIconMask(name, 0xffffff, pixels, sizeof(pixels));
    if (!side) return 0;
    uint32_t texture = ui_metal_upload_image(_renderer, 0, pixels, side * side * 4,
                                              (uint32_t)side, (uint32_t)side);
    if (texture) _textures[name] = @(texture);
    return texture;
}

// Unlike a Latin italic face, the same shear on every Core Text run
// also inclines Hangul. Blood supplies the fitted title and the clip.
// Cache only visible preview tab masks. Each is at most 52 KiB at 2x.
- (void)beginTitles { [_used removeAllObjects]; }

- (void)trimTitles {
    for (NSString *key in _titles.allKeys) {
        if ([_used containsObject:key]) continue;
        ui_metal_release_image(_renderer, _titles[key].unsignedIntValue);
        [_titles removeObjectForKey:key];
    }
}

- (uint32_t)preview:(NSString *)text size:(double)size face:(uint64_t)face {
    if (!text.length || text.length > 1024) return 0;
    NSString *key = [NSString stringWithFormat:@"%llu:%a:%@", face, size, text];
    if (_titles[key]) {
        [_used addObject:key];
        return _titles[key].unsignedIntValue;
    }
    if (_titles.count >= 128) return 0;
    enum { Width = 2 * HGTitleWidth, Height = 2 * HGTitleHeight };
    NSMutableData *mask = [NSMutableData dataWithLength:Width * Height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(mask.mutableBytes, Width, Height, 8, Width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return 0;
    CGContextScaleCTM(context, 2, 2);
    CGContextTranslateCTM(context, HGTitleLeft, HGTitleDescent);
    CGContextConcatCTM(context, CGAffineTransformMake(1, 0, 0.22, 1, 0, 0));
    NSAttributedString *title = [[NSAttributedString alloc] initWithString:text
        attributes:@{NSFontAttributeName: HGCaptionFont(size, face)}];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)title);
    if (!line) { CGContextRelease(context); return 0; }
    CTLineDraw(line, context);
    CFRelease(line);
    CGContextRelease(context);
    uint8_t *bytes = mask.mutableBytes;
    for (size_t i = 0; i < mask.length; i += 4) bytes[i] = bytes[i+1] = bytes[i+2] = 255;
    uint32_t texture = ui_metal_upload_image(_renderer, 0, bytes, mask.length, Width, Height);
    if (texture) {
        _titles[key] = @(texture);
        [_used addObject:key];
    }
    return texture;
}
@end
