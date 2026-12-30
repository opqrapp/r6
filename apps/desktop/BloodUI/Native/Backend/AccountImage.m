#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static uint64_t pictureKey;
static CGImageRef picture;

// Main-thread lookup. A key belongs to exactly one account generation.
CGImageRef dp_account_image(uint64_t key) {
    if (key == UINT64_MAX) {
        static CGImageRef signIn;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            NSURL *url = [NSBundle.mainBundle URLForResource:@"GoogleSignIn" withExtension:@"png"];
            if (!url) return;
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
            if (!source) return;
            signIn = CGImageSourceCreateImageAtIndex(source, 0, NULL);
            CFRelease(source);
        });
        return signIn;
    }
    @synchronized (NSBundle.mainBundle) {
        return key && key == pictureKey ? picture : NULL;
    }
}

void dp_account_picture_start(uint64_t key) {
    @synchronized (NSBundle.mainBundle) {
        if (picture) CGImageRelease(picture);
        picture = NULL;
        pictureKey = key;
    }
}

static CGImageRef thumbnail(CGImageSourceRef source) {
    CFStringRef identifier = CGImageSourceGetType(source);
    if (!identifier || CGImageSourceGetStatus(source) != kCGImageStatusComplete) return NULL;
    UTType *kind = [UTType typeWithIdentifier:(__bridge NSString *)identifier];
    if (![@[UTTypeJPEG, UTTypePNG, UTTypeWebP, UTTypeGIF] containsObject:kind]) return NULL;
    NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    NSInteger width = [info[(__bridge id)kCGImagePropertyPixelWidth] integerValue];
    NSInteger height = [info[(__bridge id)kCGImagePropertyPixelHeight] integerValue];
    if (width < 1 || width > 4096 || height < 1 || height > 4096) return NULL;
    NSDictionary *options = @{(__bridge id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                              (__bridge id)kCGImageSourceCreateThumbnailWithTransform:@YES,
                              (__bridge id)kCGImageSourceShouldCacheImmediately:@YES,
                              (__bridge id)kCGImageSourceThumbnailMaxPixelSize:@96};
    CGImageRef small = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    if (small && CGImageSourceGetStatusAtIndex(source, 0) != kCGImageStatusComplete) {
        CGImageRelease(small);
        return NULL;
    }
    return small;
}

static CGImageRef roundedPicture(CGImageRef image) {
    CGFloat width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (!width || !height || width > 96 || height > 96) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!space) return NULL;
    CGContextRef context = CGBitmapContextCreate(NULL, 96, 96, 8, 384, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    CGContextAddEllipseInRect(context, CGRectMake(0, 0, 96, 96));
    CGContextClip(context);
    CGFloat scale = 96 / MIN(width, height);
    width *= scale;
    height *= scale;
    CGContextDrawImage(context, CGRectMake((96-width)/2, (96-height)/2, width, height), image);
    CGImageRef result = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return result;
}

bool dp_account_picture_store(uint64_t key, const uint8_t *data, size_t count) {
    @autoreleasepool {
        if (!key || !count || count > (2 << 20)) return false;
        NSData *encoded = [NSData dataWithBytes:data length:count];
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)encoded, NULL);
        if (!source) return false;
        CGImageRef small = thumbnail(source);
        CFRelease(source);
        if (!small) return false;
        CGImageRef raw = roundedPicture(small);
        CGImageRelease(small);
        if (!raw) return false;
        @synchronized (NSBundle.mainBundle) {
            if (pictureKey == key && !picture) {
                picture = raw;
                return true;
            }
        }
        CGImageRelease(raw);
        return false;
    }
}
