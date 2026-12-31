#pragma once
#import <AppKit/AppKit.h>
#import "Hugeicons.h"

static inline NSData *DeskUIIconPNG(NSString *name) {
    NSString *png = DeskUIIconCatalog()[name];
    return png ? [[NSData alloc] initWithBase64EncodedString:png options:0] : nil;
}

static inline NSImage *DeskUIIconTemplate(NSString *name) {
    NSData *png = DeskUIIconPNG(name);
    if (!png) return nil;
    NSImage *image = [[NSImage alloc] initWithData:png];
    image.size = NSMakeSize(16, 16);
    image.template = YES;
    return image;
}

// Both renderers accept straight-alpha RGBA8. Preserve the PNG's coverage,
// including the transparent artboard margin and the holes in filled paths.
static inline size_t DeskUIIconMask(NSString *name, uint32_t rgb, uint8_t *pixels, size_t capacity) {
    NSData *data = DeskUIIconPNG(name);
    if (!data || !pixels) return 0;
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:data];
    CGImageRef source = rep.CGImage;
    if (!source) return 0;
    size_t side = CGImageGetWidth(source);
    if ((side != 32 && side != 48) || CGImageGetHeight(source) != side || capacity < side * side * 4) return 0;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) return 0;
    CGContextRef context = CGBitmapContextCreate(pixels, side, side, 8, side * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return 0;
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), source);
    CGContextRelease(context);
    for (size_t i = 0; i < side * side * 4; i += 4) {
        pixels[i] = (uint8_t)(rgb >> 16);
        pixels[i + 1] = (uint8_t)(rgb >> 8);
        pixels[i + 2] = (uint8_t)rgb;
    }
    return side;
}
