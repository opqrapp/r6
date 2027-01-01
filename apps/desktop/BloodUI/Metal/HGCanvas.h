#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalLayer.h>

NS_ASSUME_NONNULL_BEGIN

@interface HGCanvas : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithLayer:(CAMetalLayer *)layer;
- (nullable instancetype)initWithCaptureRect:(NSRect)rect;
- (nullable NSData *)capturePNG;
@end

NS_ASSUME_NONNULL_END
