#import "HGSymbols.h"
#import "../../../../packages/desktop-ui/Resources/DeskUIIconMask.h"
#import <CoreText/CoreText.h>

extern NSFont *HGCaptionFont(double size, uint64_t face);

@implementation HGSymbols {
    UiMetal *_renderer;
    NSMutableDictionary<NSString *, NSNumber *> *_textures;
    NSMutableDictionary<NSString *, NSNumber *> *_ui3;
    NSMutableDictionary<NSString *, NSNumber *> *_titles;
    NSMutableSet<NSString *> *_used;
}

- (instancetype)initWithRenderer:(UiMetal *)renderer {
    self = [super init];
    if (self) {
        _renderer = renderer;
        _textures = [NSMutableDictionary dictionary];
        _ui3 = [NSMutableDictionary dictionary];
        _titles = [NSMutableDictionary dictionary];
        _used = [NSMutableSet set];
    }
    return self;
}

// At most 64 system symbols at 48x48. Keep their coverage only, so changing
// appearance, accent or focus never invalidates a texture or recolors a file.
- (uint32_t)textureFor:(NSString *)name {
    // The finite UI3 collection never consumes a slot in the system-symbol cache.
    if ([name hasPrefix:@"icon."]) {
        NSNumber *cached = _ui3[name];
        if (cached) return cached.unsignedIntValue;
        uint8_t pixels[48 * 48 * 4];
        size_t side = DeskUIIconMask(name, 0xffffff, pixels, sizeof(pixels));
        if (side) {
            uint32_t id = ui_metal_upload_image(_renderer, 0, pixels, side * side * 4, (uint32_t)side, (uint32_t)side);
            if (id) {
                _ui3[name] = @(id);
                return id;
            }
        }
    }
    NSNumber *cached = _textures[name];
    if (cached) return cached.unsignedIntValue;
    if (_textures.count >= 64) return 0;
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if (!image) image = [NSImage imageWithSystemSymbolName:@"questionmark.circle" accessibilityDescription:nil];
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:16
                                                                                       weight:NSFontWeightMedium];
    image = [image imageWithSymbolConfiguration:config] ?: image;
    CGFloat length = MAX(image.size.width, image.size.height);
    if (!(length > 0)) return 0;
    enum { Side = 48 };
    uint8_t pixels[Side * Side * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(pixels, Side, Side, 8, Side * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return 0;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    CGFloat w = image.size.width * Side / length, h = image.size.height * Side / length;
    [image drawInRect:NSMakeRect((Side-w)/2, (Side-h)/2, w, h) fromRect:NSZeroRect
            operation:NSCompositingOperationSourceOver fraction:1];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    for (size_t i = 0; i < sizeof(pixels); i += 4) pixels[i] = pixels[i+1] = pixels[i+2] = 255;
    uint32_t texture = ui_metal_upload_image(_renderer, 0, pixels, sizeof(pixels), Side, Side);
    if (texture) _textures[name] = @(texture);
    return texture;
}
// Unlike a Latin italic face, the same shear on every Core Text run
// also inclines Hangul. Blood supplies the fitted title and the clip.
// Cache only visible 13pt tab masks. Each is at most 52 KiB at 2x.
- (void)beginTitles { [_used removeAllObjects]; }

- (void)trimTitles {
    for (NSString *key in _titles.allKeys) {
        if ([_used containsObject:key]) continue;
        ui_metal_release_image(_renderer, _titles[key].unsignedIntValue);
        [_titles removeObjectForKey:key];
    }
}

- (uint32_t)preview:(NSString *)text selected:(BOOL)selected {
    if (!text.length || text.length > 1024) return 0;
    NSString *key = [selected ? @"1" : @"0" stringByAppendingString:text];
    if (_titles[key]) {
        [_used addObject:key];
        return _titles[key].unsignedIntValue;
    }
    if (_titles.count >= 128) return 0;
    enum { Width = 332, Height = 40 };
    NSMutableData *mask = [NSMutableData dataWithLength:Width * Height * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(mask.mutableBytes, Width, Height, 8, Width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return 0;
    CGContextScaleCTM(context, 2, 2);
    CGContextTranslateCTM(context, 0, 6);
    CGContextConcatCTM(context, CGAffineTransformMake(1, 0, 0.22, 1, 0, 0));
    NSAttributedString *title = [[NSAttributedString alloc] initWithString:text
        attributes:@{NSFontAttributeName: HGCaptionFont(13, selected)}];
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
