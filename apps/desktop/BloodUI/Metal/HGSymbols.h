#import <AppKit/AppKit.h>
#import "ui_abi.h"

// Mask dimensions in points, relative to the title baseline.
enum { HGTitleWidth = 166, HGTitleHeight = 20, HGTitleLeft = 2, HGTitleDescent = 6 };

// One atlas per renderer. Colors and placement come from Blood on every draw.
@interface HGSymbols : NSObject
- (instancetype)initWithRenderer:(UiMetal *)renderer;
- (uint32_t)textureFor:(NSString *)name;
- (void)beginTitles;
- (uint32_t)preview:(NSString *)text size:(double)size face:(uint64_t)face;
- (void)trimTitles;
@end
