#import <Foundation/Foundation.h>
#import "StoreArguments.h"
#import <ImageIO/ImageIO.h>

// The workspace resolves and authorizes the asset path before either call.
// Reading dimensions must not decode the full-size photo.
static CGImageSourceRef sourceForAsset(const uint8_t *bytes, size_t length) {
    if (!length || memchr(bytes, 0, length)) return NULL;
    NSString *path = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    if (!path.absolutePath) return NULL;
    NSURL *url = [NSURL fileURLWithPath:path isDirectory:NO];
    NSDictionary *options = @{ (__bridge NSString *)kCGImageSourceShouldCache: @NO };
    return CGImageSourceCreateWithURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)options);
}

bool dp_document_size(const uint8_t *bytes, size_t length, uint64_t *out, size_t count) {
    if (count != 3) return false;
    CGImageSourceRef source = sourceForAsset(bytes, length);
    if (!source) return false;
    NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    CFRelease(source);
    out[0] = [info[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedLongLongValue];
    out[1] = [info[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedLongLongValue];
    out[2] = [info[(__bridge NSString *)kCGImagePropertyOrientation] unsignedLongLongValue];
    return out[0] && out[1];
}

// Ownership passes to the renderer, which releases the thumbnail after upload.
uint64_t dp_document_thumbnail(const uint8_t *bytes, size_t length) {
    CGImageSourceRef source = sourceForAsset(bytes, length);
    if (!source) return 0;
    NSDictionary *options = @{
        (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @960,
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES
    };
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    return (uint64_t)(uintptr_t)image;
}

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

size_t dp_attachment_extension(const uint8_t *mime, size_t length, const uint8_t *label, size_t size,
                               uint8_t *output, size_t capacity) {
    NSString *type = [[NSString alloc] initWithBytes:mime length:length encoding:NSUTF8StringEncoding];
    NSString *name = [[NSString alloc] initWithBytes:label length:size encoding:NSUTF8StringEncoding];
    UTType *uti = type.length ? [UTType typeWithMIMEType:type] : nil;
    NSString *ext = uti.preferredFilenameExtension;
    if (!ext.length || (name.pathExtension.length && [uti isEqual:[UTType typeWithFilenameExtension:name.pathExtension]]))
        return 0;
    NSData *bytes = [ext dataUsingEncoding:NSUTF8StringEncoding];
    if (bytes.length <= capacity && bytes.length) memcpy(output, bytes.bytes, bytes.length);
    return bytes.length;
}

bool dp_attachment_export(const uint8_t *original, size_t n, const uint8_t *destination, size_t count) {
    NSString *from = [[NSString alloc] initWithBytes:original length:n encoding:NSUTF8StringEncoding];
    NSString *to = [[NSString alloc] initWithBytes:destination length:count encoding:NSUTF8StringEncoding];
    if (!from.absolutePath || !to.absolutePath) return false;
    NSURL *source = [NSURL fileURLWithPath:from isDirectory:NO];
    NSURL *target = [NSURL fileURLWithPath:to isDirectory:NO];
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files fileExistsAtPath:to]) return [files copyItemAtURL:source toURL:target error:nil];
    NSURL *stage = [files URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
                        appropriateForURL:target create:YES error:nil];
    if (!stage) return false;
    NSURL *tmp = [stage URLByAppendingPathComponent:@"copy" isDirectory:NO];
    BOOL done = [files copyItemAtURL:source toURL:tmp error:nil] &&
        [files replaceItemAtURL:target withItemAtURL:tmp backupItemName:nil options:0 resultingItemURL:nil error:nil];
    [files removeItemAtURL:stage error:nil];
    return done;
}

static NSMutableDictionary<NSNumber *, NSData *> *imageData(void) {
    static dispatch_once_t once;
    static NSMutableDictionary *items;
    dispatch_once(&once, ^{ items = [NSMutableDictionary new]; });
    return items;
}

void dp_image_register(uint64_t key, NSData *data) {
    @synchronized(imageData()) { imageData()[@(key)] = data; }
}

size_t dp_image_bytes(uint64_t key, uint8_t *out, size_t capacity) {
    NSData *data;
    @synchronized(imageData()) { data = imageData()[@(key)]; }
    if (data.length <= capacity && data.length) memcpy(out, data.bytes, data.length);
    return data.length;
}

// Serialize decoding when a cancelled paste is followed immediately by another.
uint64_t dp_image_check(const uint8_t *bytes, size_t length, HGPictureKind kind) {
    static dispatch_once_t once;
    static NSObject *lock;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    @synchronized(lock) {
        @autoreleasepool {
            NSString *type = kind == HGPicturePNG ? UTTypePNG.identifier :
                             kind == HGPictureJPEG ? UTTypeJPEG.identifier : UTTypeTIFF.identifier;
            NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO];
            CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
            if (!source) return 0;
            uint64_t result = 0;
            if ([type isEqualToString:(__bridge NSString *)CGImageSourceGetType(source)] &&
                CGImageSourceGetStatus(source) == kCGImageStatusComplete) {
                if (CGImageSourceGetCount(source) != 1) result = 2;
                else {
                    NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
                    uint64_t width = [info[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedLongLongValue];
                    uint64_t height = [info[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedLongLongValue];
                    if (width && height && width > 64000000 / height) result = 3;
                    else if (width && height) {
                        NSDictionary *opts = @{ (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                                                (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @960 };
                        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)opts);
                        if (image && CGImageSourceGetStatusAtIndex(source, 0) == kCGImageStatusComplete) result = 1;
                        if (image) CGImageRelease(image);
                    }
                }
            }
            CFRelease(source);
            return result;
        }
    }
}
