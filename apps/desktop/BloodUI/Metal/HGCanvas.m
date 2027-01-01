#import "HGCanvas.h"
#import "Renderer/HGRenderer.h"
#import "HGOverlay.h"
#import "HGPictures.h"
#import "HGSymbols.h"

#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>

#import "CaptionFaces.h"

// Blood UI orders fills, pictures and glyphs within each draw band.
// Blood UI 0.0.27 stores TextRun.size_milli in 1/64 points.
static const double TextUnitsPerPoint = 64.0;
enum { MaxRuns = 16384, MaxQuads = 65536, MaxTextBytes = 4 * 1024 * 1024 };

@implementation HGCanvas {
@package
    UiMetal *renderer;
    CAMetalLayer *surface;
    NSMutableData *quads, *runs, *bytes;
    blood_f32x4 clip;
    NSMutableData *panelClips;
    HGOverlay overlay;
    BOOL ready;
    CGFloat pixelScale;
    NSRect capture;
    NSString *selectedFamily;
    HGPictures *pictures;
    HGSymbols *symbols;
    uint8_t faces[HGHangulBoldItalic + 1];
}

- (nullable instancetype)initWithLayer:(CAMetalLayer *)layer {
    return [self initWithSurface:layer capture:NSZeroRect];
}

- (nullable instancetype)initWithCaptureRect:(NSRect)rect {
    if (NSIsEmptyRect(rect) || !isfinite(rect.origin.x) || !isfinite(rect.origin.y)) return nil;
    // Enclose the selected area on the 2x pixel grid. Bound the readback to 128 MiB.
    NSRect pixels = NSIntegralRect(NSMakeRect(rect.origin.x * 2, rect.origin.y * 2,
                                             rect.size.width * 2, rect.size.height * 2));
    CGFloat w = ceil(pixels.size.width / 2), h = ceil(pixels.size.height / 2);
    if (!(w > 0 && h > 0 && w <= 8192 && h <= 8192 && w * h <= 8388608)) return nil;
    return [self initWithSurface:nil capture:pixels];
}

- (nullable instancetype)initWithSurface:(CAMetalLayer *)layer capture:(NSRect)pixels {
    self = [super init];
    if (!self) return nil;
    surface = layer;
    capture = NSMakeRect(pixels.origin.x / 2, pixels.origin.y / 2,
                         pixels.size.width / 2, pixels.size.height / 2);
    renderer = ui_metal_create((__bridge void *)layer, 1, 1, layer ? layer.contentsScale : 2, !layer);
    if (!renderer) return nil;
    const uint8_t defaults[] = {0, 2, 16, 17, 4, 0, 2, 3, 0, 2, 16, 17, 3, 6, 1, 3};
    memcpy(faces, defaults, sizeof(defaults));
    // Renderer slots 16–21 are built-in fallbacks and 22–26 are editor fonts.
    const struct { HGInterFace face; uint8_t slot; } inter[] = {
        {HGInterRegular, 27}, {HGInterMedium, 28}, {HGInterSemiBold, 29}
    };
    for (size_t i = 0; i < sizeof(inter) / sizeof(inter[0]); ++i) {
        HGInterFace face = inter[i].face;
        uint8_t slot = inter[i].slot;
        NSData *name = [HGInterName(face) dataUsingEncoding:NSUTF8StringEncoding];
        faces[face] = ui_metal_register_face(renderer, slot, name.bytes, name.length, 0)
            ? slot : defaults[HGCaptionWeight(face)];
    }
    for (uint32_t i = 2; i <= 7; ++i) {
        if (i == 4) continue;
        NSString *font = i == 2 ? @"Helvetica-Oblique" : i == 3 ? @"Helvetica-BoldOblique" : HGFontName(nil, i);
        NSData *name = [font dataUsingEncoding:NSUTF8StringEncoding];
        if (ui_metal_register_face(renderer, 14 + i, name.bytes, name.length, 0)) faces[i] = 14 + i;
        else if (i < 4) return nil;
    }
    const struct { HGHangulItalicFace face; uint8_t base, slot; } italics[] = {
        {HGHangulItalic, 5, 30}, {HGHangulMediumItalic, 6, 31}, {HGHangulBoldItalic, 7, 32}
    };
    for (size_t i = 0; i < sizeof(italics) / sizeof(italics[0]); ++i) {
        uint8_t base = italics[i].base, slot = italics[i].slot;
        faces[italics[i].face] = HGRegisterItalicFace(renderer, slot, HGFontName(nil, base))
            ? slot : faces[base];
    }
    symbols = [[HGSymbols alloc] initWithRenderer:renderer];
    pictures = [[HGPictures alloc] initWithRenderer:renderer];
    quads = [NSMutableData data];
    runs = [NSMutableData data];
    bytes = [NSMutableData data];
    panelClips = [NSMutableData data];
    return self;
}

- (nullable NSData *)capturePNG {
    if (surface || !renderer) return nil;
    size_t w = 2 * (size_t)ceil(capture.size.width);
    size_t h = 2 * (size_t)ceil(capture.size.height);
    size_t size = w * h * 4;
    NSMutableData *pixels = [NSMutableData dataWithLength:size];
    if (!pixels || ui_metal_read_pixels(renderer, pixels.mutableBytes, size) != size) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    // Only expose the selected pixels, excluding any padding to whole Metal points.
    CGImageRef image = space && provider ? CGImageCreate(capture.size.width * 2, capture.size.height * 2, 8, 32,
        w * 4, space, kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst,
        provider, NULL, false, kCGRenderingIntentDefault) : NULL;
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    if (!image) return nil;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

- (void)dealloc {
    if (renderer) ui_metal_destroy(renderer);
}
@end

#ifdef R6_NATIVE_CHECKS
BOOL saveCheckFrame(HGCanvas *canvas, NSString *path) {
    return canvas && ui_metal_screenshot(canvas->renderer, path.fileSystemRepresentation);
}
#endif

static HGCanvas *canvas(uint64_t handle) {
    return (__bridge HGCanvas *)(void *)(uintptr_t)handle;
}

static void selectFamily(HGCanvas *c, const uint8_t *bytes, size_t count) {
    if (!count && !c->selectedFamily) return;
    NSString *family = count ? [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding] : nil;
    if ([family isEqual:c->selectedFamily]) return;
    c->selectedFamily = family;
    for (uint32_t i = 0; i < 5; ++i) {
        uint32_t face = i == 4 ? 12 : i;
        NSString *font = HGFontName(family, face);
        uint8_t slot = 22 + i;
        bool registered;
        if (face == 2 || face == 3) {
            registered = HGRegisterItalicFace(c->renderer, slot, font);
        } else {
            NSData *name = [font dataUsingEncoding:NSUTF8StringEncoding];
            registered = name.length && ui_metal_register_face(c->renderer, slot, name.bytes, name.length, 0);
        }
        c->faces[i == 4 ? 15 : 8 + i] = registered ? slot : c->faces[face];
    }
}

void hg_os_begin(uint64_t handle, double width, double height, const uint8_t *family, size_t count) {
    HGCanvas *c = canvas(handle);
    selectFamily(c, family, count);
    [c->pictures begin];
    [c->symbols beginTitles];
    c->overlay = (HGOverlay){0};
    c->panelClips.length = 0;
    c->quads.length = c->runs.length = c->bytes.length = 0;
    CGFloat scale = c->surface ? c->surface.contentsScale : 2;
    if (!c->surface) {
        width = c->capture.size.width;
        height = c->capture.size.height;
    }
    c->ready = width > 0 && height > 0 && width <= UINT32_MAX && height <= UINT32_MAX &&
               scale > 0 && isfinite(scale);
    if (!c->ready) return;

    c->pixelScale = scale;
    ui_metal_resize(c->renderer, (uint32_t)ceil(width), (uint32_t)ceil(height), scale);
}

void hg_os_clip(uint64_t handle, double x, double y, double w, double h) {
    HGCanvas *c = canvas(handle);
    c->clip = (blood_f32x4){x - c->capture.origin.x, y - c->capture.origin.y, w, h};
}

static float linear(uint8_t channel) {
    float s = channel / 255.0f;
    return s <= 0.04045f ? s / 12.92f : powf((s + 0.055f) / 1.055f, 2.4f);
}

void hg_os_quad(uint64_t handle, const QuadInst *instances, size_t count, bool floating) {
    HGCanvas *c = canvas(handle);
    if (!c->ready) return;
    if (count != 1 || !instances || c->quads.length >= MaxQuads * sizeof(QuadInst)) {
        c->ready = NO;
        return;
    }
    QuadInst q = instances[0];
    q.rect[0] -= c->capture.origin.x;
    q.rect[1] -= c->capture.origin.y;
    q.clip = c->clip;
    if (floating) q.flags |= HGOverlayFlags(&c->overlay, HGQuad);
    [c->quads appendBytes:&q length:sizeof(q)];
}

void hg_os_fill(uint64_t handle, double x, double y, double width, double height,
                double radius, uint64_t rgb, double opacity, bool body, bool floating) {
    HGCanvas *c = canvas(handle);
    if (!c->ready || width <= 0 || height <= 0) return;
    if (c->quads.length >= MaxQuads * sizeof(QuadInst)) {
        c->ready = NO;
        return;
    }
    // The quad shader uses source factor One. Premultiply linear RGB
    // before coverage so translucent hovers and fades never add white.
    float alpha = (float)opacity;
    QuadInst q = {
        .rect = {x - c->capture.origin.x, y - c->capture.origin.y, width, height},
        .radii = {radius, radius, radius, radius},
        .fill = {linear(rgb >> 16) * alpha, linear(rgb >> 8) * alpha, linear(rgb) * alpha, alpha}
    };
    if (body) q.clip = c->clip;
    if (floating) q.flags = HGOverlayFlags(&c->overlay, HGQuad);
    [c->quads appendBytes:&q length:sizeof(q)];
}

static void appendText(uint64_t handle, double x, double y, double width, double size, uint64_t rgb, double opacity,
                bool body, bool center, uint64_t face, bool floating, const uint8_t *data, size_t length) {
    HGCanvas *c = canvas(handle);
    if (!c->ready || width <= 0 || !length) return;
    uint8_t font = face < sizeof(c->faces) ? c->faces[face] : 0;
    float metrics[4];
    if (c->runs.length >= MaxRuns * sizeof(TextRun) || length > MaxTextBytes - c->bytes.length ||
        !(size >= 1 && size <= UINT16_MAX / TextUnitsPerPoint) || !ui_metal_font_metrics(c->renderer, size, font, metrics)) {
        c->ready = NO;
        return;
    }
    // UI centers single lines vertically. Use two em so fallback glyphs fit
    // and the renderer never starts its own paragraph wrapping pass.
    double height = 2 * size;
    double top = y - (height + metrics[0] - metrics[1]) / 2;
    TextRun run = {
        .rect = {x, top, width, height},
        .byte_off = (uint32_t)c->bytes.length,
        .byte_len = (uint32_t)length,
        .size_milli = (uint16_t)lround(size * TextUnitsPerPoint),
        .face = font,
        .align = center ? 1 : 0,
        .rgba = {(uint8_t)(rgb >> 16), (uint8_t)(rgb >> 8), (uint8_t)rgb, (uint8_t)lround(255 * opacity)}
    };
    if (body) run.clip = c->clip;
    if (floating) {
        // Banded text uses the first lane as a clip index. The active inline
        // field can be much wider than its panel, especially while composing.
        uint32_t index = UI_NO_CLIP;
        if (body) {
            index = (uint32_t)(c->panelClips.length / sizeof(ClipRect));
            ClipRect clip = {.rect = c->clip};
            [c->panelClips appendBytes:&clip length:sizeof(clip)];
        }
        HGOverlayFlags(&c->overlay, HGText);
        const uint32_t clipAndBand[] = {index, c->overlay.band, 0, 0};
        memcpy(&run.clip, clipAndBand, sizeof(run.clip));
        run.align |= HGRunOverlay | UI_RUN_CLIP_INDEX | UI_RUN_BANDED;
    }
    [c->bytes appendBytes:data length:length];
    [c->runs appendBytes:&run length:sizeof(run)];
}

// Mixed captions use CoreText origins and the registered Korean fallback in both paths.
static bool captionRuns(double size, uint64_t face, const uint8_t *data, size_t length,
                        void (^visit)(double, double, uint64_t, NSData *)) {
    uint64_t weight = HGCaptionWeight(face);
    if (weight != 0 && weight != 1 && weight != 12 && weight != 14) return false;
    size_t index = 0;
    while (index < length && data[index] < 128) ++index;
    if (index == length) return false;
    NSString *text = [[NSString alloc] initWithBytes:data length:length encoding:NSUTF8StringEncoding];
    if (!text) return false;
    NSDictionary *attrs = @{NSFontAttributeName: HGCaptionFont(size, face)};
    NSAttributedString *value = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)value);
    if (!line) return false;
    NSUInteger fallback = HGCaptionHangulFace(face);
    double width = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    for (id object in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)object;
        NSDictionary *attributes = (__bridge NSDictionary *)CTRunGetAttributes(run);
        NSFont *font = attributes[NSFontAttributeName];
        BOOL korean = [font.fontName isEqualToString:HGFontName(nil, fallback)];
        CFRange range = CTRunGetStringRange(run);
        NSString *part = [text substringWithRange:NSMakeRange(range.location, range.length)];
        visit(width, CTLineGetOffsetForStringIndex(line, range.location, NULL),
              korean ? fallback : face, [part dataUsingEncoding:NSUTF8StringEncoding]);
    }
    CFRelease(line);
    return true;
}

double hg_os_label_width(uint64_t handle, double size, uint64_t face, const uint8_t *data, size_t length) {
    HGCanvas *c = canvas(handle);
    if (!c->ready || !data || !length || face >= sizeof(c->faces) || !(size >= 1 && size <= 256)) return 0;
    if (length > 1048576) return DBL_MAX;
    @autoreleasepool {
        __block double required = 0;
        if (captionRuns(size, face, data, length, ^(double lineWidth, double origin, uint64_t slot, NSData *part) {
            double extent = origin + ui_metal_measure_text(c->renderer, part.bytes, part.length,
                                                          size, c->faces[slot], NULL, 0);
            // Centering uses the CoreText line width. Reserve a matching margin
            // on both sides if the Metal face extends past that line.
            required = MAX(required, lineWidth + 2 * MAX(0, extent - lineWidth));
        })) return required;
        return ui_metal_measure_text(c->renderer, data, length, size, c->faces[face], NULL, 0);
    }
}

void hg_os_text(uint64_t handle, double x, double y, double width, double size, uint64_t rgb, double opacity,
                bool body, bool center, uint64_t face, bool floating, bool previewItalic,
                const uint8_t *data, size_t length) {
    if (!data || !length || length > MaxTextBytes || !(size >= 1 && size <= UINT16_MAX / TextUnitsPerPoint)) return;
    HGCanvas *c = canvas(handle);
    x -= c->capture.origin.x;
    y -= c->capture.origin.y;
    if (previewItalic) {
        if (!c->ready || width <= 0) return;
        NSString *name = [[NSString alloc] initWithBytes:data length:length encoding:NSUTF8StringEncoding];
        uint32_t mask = [c->symbols preview:name size:size face:face];
        if (mask && c->pictures.instances.length < 512 * sizeof(ImageInst)) {
            ImageInst title = {
                .flags = floating ? HGOverlayFlags(&c->overlay, HGImage) : 0,
                .image = mask, .clip = c->clip,
                .rect = {x - HGTitleLeft, y - HGTitleHeight + HGTitleDescent, HGTitleWidth, HGTitleHeight},
                .uv = {0, 0, 1, 1}, .tint = {linear(rgb >> 16), linear(rgb >> 8), linear(rgb), (float)opacity}
            };
            [c->pictures.instances appendBytes:&title length:sizeof(title)];
            return;
        }
    }
    if (captionRuns(size, face, data, length, ^(double lineWidth, double origin, uint64_t slot, NSData *part) {
        double left = origin + (center ? MAX(0, (width - lineWidth) / 2) : 0);
        if (left < width) appendText(handle, x + left, y, width - left, size, rgb, opacity, body, false,
                                     slot, floating, part.bytes, part.length);
    })) return;
    appendText(handle, x, y, width, size, rgb, opacity, body, center, face, floating, data, length);
}

void hg_os_symbol(uint64_t handle, double x, double y, double side, uint64_t rgb, double opacity, bool floating,
                  const uint8_t *bytes, size_t count) {
    HGCanvas *c = canvas(handle);
    if (!c->ready || !bytes || !count || count > 64 || !(side > 0 && side <= 64)) return;
    NSString *name = [[NSString alloc] initWithBytes:bytes length:count encoding:NSASCIIStringEncoding];
    if (!name || c->pictures.instances.length >= 512 * sizeof(ImageInst)) return;
    uint32_t texture = [c->symbols textureFor:name];
    if (!texture) return;
    // Snap the mask origin to avoid blurring small strokes between pixels.
    x = round(x * c->pixelScale) / c->pixelScale - c->capture.origin.x;
    y = round(y * c->pixelScale) / c->pixelScale - c->capture.origin.y;
    ImageInst instance = {
        .flags = floating ? HGOverlayFlags(&c->overlay, HGImage) : 0,
        .image = texture, .rect = {x, y, side, side}, .clip = c->clip,
        .uv = {0, 0, 1, 1}, .tint = {linear(rgb >> 16), linear(rgb >> 8), linear(rgb), (float)opacity}
    };
    [c->pictures.instances appendBytes:&instance length:sizeof(instance)];
}

void hg_os_image(uint64_t handle, uint64_t document, uint64_t key, double x, double y, double w, double h, double opacity, bool floating) {
    HGCanvas *c = canvas(handle);
    if (!c->ready || w <= 0 || h <= 0) return;
    blood_f32x4 rect = {x - c->capture.origin.x, y - c->capture.origin.y, w, h};
    uint32_t flags = floating ? HGOverlayFlags(&c->overlay, HGImage) : 0;
    [c->pictures appendDocument:document key:key rect:rect clip:c->clip opacity:opacity flags:flags];
}

bool hg_os_present(uint64_t handle) {
    HGCanvas *c = canvas(handle);
    [c->pictures trim];
    [c->symbols trimTitles];
    if (!c->ready) return false;
    c->ready = NO;
    NSData *images = c->pictures.instances;
    return ui_metal_render_frame(
        c->renderer, c->quads.bytes, (uint32_t)(c->quads.length / sizeof(QuadInst)),
        NULL, 0, NULL, 0, c->runs.bytes, (uint32_t)(c->runs.length / sizeof(TextRun)),
        c->bytes.bytes, c->bytes.length, NULL, 0, images.bytes, (uint32_t)(images.length / sizeof(ImageInst)),
        c->panelClips.bytes, (uint32_t)(c->panelClips.length / sizeof(ClipRect)), 0,
        UI_METAL_FRAME_NO_GLYPH_BUDGET
    ) != 0;
}
