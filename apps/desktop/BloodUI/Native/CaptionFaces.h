#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>

// Blood font slots in deskui/Components/Typography/inter.blood.
typedef NS_ENUM(uint8_t, HGInterFace) {
    HGInterRegular = 18, HGInterMedium = 19, HGInterSemiBold = 20,
};

// Drawing-only slots in Editor/render.blood.
typedef NS_ENUM(uint8_t, HGHangulItalicFace) {
    HGHangulItalic = 21, HGHangulMediumItalic = 22, HGHangulBoldItalic = 23,
};

extern CTFontDescriptorRef HGCreateItalicDescriptor(NSString *name) CF_RETURNS_RETAINED;
extern NSString *HGInterName(uint64_t face);
extern uint64_t HGCaptionWeight(uint64_t face);
extern NSUInteger HGCaptionHangulFace(uint64_t face);
extern NSFont *HGCaptionFont(double size, uint64_t face);
extern NSString *HGFontName(NSString *family, uint64_t face);
