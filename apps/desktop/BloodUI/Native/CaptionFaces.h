#import <AppKit/AppKit.h>

// Blood font slots in deskui/Components/Typography/inter.blood.
// Preview masks occupy the preceding two slots.
typedef NS_ENUM(uint8_t, HGInterFace) {
    HGInterRegular = 18, HGInterMedium = 19, HGInterSemiBold = 20,
};

extern NSString *HGInterName(uint64_t face);
extern uint64_t HGCaptionWeight(uint64_t face);
extern NSUInteger HGCaptionHangulFace(uint64_t face);
extern NSFont *HGCaptionFont(double size, uint64_t face);
extern NSString *HGFontName(NSString *family, uint64_t face);
