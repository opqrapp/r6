#import <AppKit/AppKit.h>
#import "ui_abi.h"

// One atlas per renderer. Colors and placement come from Blood on every draw.
@interface HGSymbols : NSObject
- (instancetype)initWithRenderer:(UiMetal *)renderer;
- (uint32_t)textureFor:(NSString *)name;
- (void)beginTitles;
- (uint32_t)preview:(NSString *)text selected:(BOOL)selected;
- (void)trimTitles;
@end
