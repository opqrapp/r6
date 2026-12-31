#ifdef R6_BLOOD_UNIT
#import <Foundation/Foundation.h>
#import "StoreArguments.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
extern void dp_image_register(uint64_t, NSData *);

// Generate deterministic bytes without opening AppKit or the system pasteboard.
bool dp_fixture_image(uint64_t key, HGPictureKind kind, uint64_t count, bool large) {
    @autoreleasepool {
        if (!count) { dp_image_register(key, nil); return true; }
        CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(NULL, large ? 1200 : 3, large ? 600 : 2, 8, 0, rgb,
                                                     kCGImageAlphaNoneSkipLast);
        CGColorSpaceRelease(rgb);
        if (!context) return false;
        CGImageRef image = CGBitmapContextCreateImage(context);
        CGContextRelease(context);
        if (!image) return false;
        NSString *type = kind == HGPicturePNG ? UTTypePNG.identifier :
                         kind == HGPictureJPEG ? UTTypeJPEG.identifier : UTTypeTIFF.identifier;
        NSMutableData *data = [NSMutableData data];
        CGImageDestinationRef output = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
                                                                        (__bridge CFStringRef)type, count, NULL);
        if (!output) { CGImageRelease(image); return false; }
        for (uint64_t i = 0; i < count; i++) CGImageDestinationAddImage(output, image, NULL);
        bool ok = CGImageDestinationFinalize(output);
        CGImageRelease(image);
        CFRelease(output);
        if (ok) dp_image_register(key, data);
        return ok;
    }
}

bool dp_fixture_thumbnail(uint64_t pointer, uint64_t width, uint64_t height) {
    CGImageRef image = (CGImageRef)(uintptr_t)pointer;
    if (!image) return false;
    bool ok = CGImageGetWidth(image) == width && CGImageGetHeight(image) == height;
    CGImageRelease(image);
    return ok;
}
#endif
