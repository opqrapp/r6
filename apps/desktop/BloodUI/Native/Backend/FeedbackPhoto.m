#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#ifndef R6_BLOOD_TESTS
#import "../../Metal/HGCanvas.h"
#import "outline.h"
#endif

// Parked organizations in one window may each have a pending image.
// Never look up a worker's photo by the
// current window or reuse an old texture key for a newly rendered frame.
@interface DPFeedbackPhoto : NSObject
@property(nonatomic) uint64_t window;
@property(nonatomic) NSData *png;
@end
@implementation DPFeedbackPhoto
@end

static NSMutableDictionary<NSNumber *, DPFeedbackPhoto *> *photos(void) {
    static dispatch_once_t once;
    static NSMutableDictionary *items;
    dispatch_once(&once, ^{ items = [NSMutableDictionary new]; });
    return items;
}

void dp_feedback_release(uint64_t key) {
    @synchronized(photos()) { [photos() removeObjectForKey:@(key)]; }
}

void dp_feedback_close(uint64_t window) {
    @synchronized(photos()) {
        for (NSNumber *key in photos().allKeys) {
            if (photos()[key].window == window) [photos() removeObjectForKey:key];
        }
    }
}

// The attachment checkbox captures the image. Opening its preview is optional.
size_t dp_feedback_photo(uint64_t window, uint64_t key, uint8_t *out, size_t size) {
    DPFeedbackPhoto *item;
    @synchronized(photos()) {
        item = photos()[@(key)];
        if (!item || item.window != window) return 0;
    }
    if (size >= item.png.length) memcpy(out, item.png.bytes, item.png.length);
    return item.png.length;
}

CGImageRef dp_feedback_thumbnail(uint64_t key) CF_RETURNS_RETAINED {
    NSData *data;
    @synchronized(photos()) { data = photos()[@(key)].png; }
    if (!data) return NULL;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return NULL;
    NSDictionary *options = @{
        (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @960,
        (__bridge id)kCGImageSourceShouldCacheImmediately: @YES
    };
    CGImageRef thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    return thumbnail;
}

static uint64_t registerPhoto(uint64_t window, NSData *png) {
    static uint64_t next;
    if (!png.length || png.length > 8 << 20) return 0;
    DPFeedbackPhoto *item = [DPFeedbackPhoto new];
    item.window = window;
    item.png = png;
    @synchronized(photos()) {
        if (next == UINT64_MAX || photos().count >= 16) return 0;
        photos()[@(++next)] = item;
        return next;
    }
}

#ifdef R6_BLOOD_TESTS
uint64_t dp_feedback_canvas(double width, double height) {
    (void)width; (void)height;
    return 0;
}
uint64_t dp_feedback_finish(uint64_t canvas, uint64_t window, uint64_t snapshot) {
    (void)canvas; (void)window; (void)snapshot;
    return 0;
}
uint64_t dp_test_feedback_photo(uint64_t window, const uint8_t *bytes, size_t count) {
    return registerPhoto(window, [NSData dataWithBytes:bytes length:count]);
}
#else
uint64_t dp_feedback_canvas(double width, double height) {
    HGCanvas *canvas = [[HGCanvas alloc] initWithCaptureRect:NSMakeRect(0, 0, width, height)];
    return (uint64_t)CFBridgingRetain(canvas);
}
uint64_t dp_feedback_finish(uint64_t canvas, uint64_t window, uint64_t snapshot) {
    HGCanvas *shot = CFBridgingRelease((CFTypeRef)canvas);
    return hg_render_feedback(snapshot, canvas) ? registerPhoto(window, shot.capturePNG) : 0;
}
#endif
