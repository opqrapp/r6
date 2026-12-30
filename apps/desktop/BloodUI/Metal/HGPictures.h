#import <Foundation/Foundation.h>
#import "ui_abi.h"

@interface HGPictures : NSObject
@property(nonatomic, readonly) NSMutableData *instances;
- (instancetype)initWithRenderer:(UiMetal *)renderer;
- (void)begin;
- (void)appendDocument:(uint64_t)document key:(uint64_t)key rect:(blood_f32x4)rect clip:(blood_f32x4)clip opacity:(double)opacity floating:(BOOL)floating;
- (void)trim;
@end
