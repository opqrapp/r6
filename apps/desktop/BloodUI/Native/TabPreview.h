#import "InputView.h"

@interface HGTabPreview : NSObject
- (void)showTab:(uint64_t)tab from:(HGInputView *)source at:(NSPoint)point;
- (void)hide;
@end

void positionTabWindow(HGInputView *view, NSPoint point, HGInputView *source);
