#import "CaptionFaces.h"
#import <CoreText/CoreText.h>
#include <assert.h>

static CTFontRef italicFont(NSString *name) CF_RETURNS_RETAINED {
    CTFontDescriptorRef descriptor = HGCreateItalicDescriptor(name);
    assert(descriptor);
    CTFontRef font = CTFontCreateWithFontDescriptor(descriptor, 18, NULL);
    CFRelease(descriptor);
    assert(font);
    return font;
}

void testEditorItalicFonts(void) {
    for (NSNumber *face in @[@2, @3]) {
        NSString *name = HGFontName(@"Apple SD Gothic Neo", face.unsignedIntegerValue);
        assert(name.length);
        CTFontRef plain = CTFontCreateWithName((__bridge CFStringRef)name, 18, NULL);
        CTFontRef italic = italicFont(name);
        assert(CTFontGetMatrix(italic).c > 0);
        assert([CFBridgingRelease(CTFontCopyPostScriptName(italic)) isEqual:name]);
        UniChar syllable = 0xd55c; // 한
        CGGlyph glyph;
        assert(CTFontGetGlyphsForCharacters(plain, &syllable, &glyph, 1));
        assert(CTFontGetAdvancesForGlyphs(plain, kCTFontOrientationHorizontal, &glyph, NULL, 1) ==
               CTFontGetAdvancesForGlyphs(italic, kCTFontOrientationHorizontal, &glyph, NULL, 1));
        CFRelease(plain);
        CFRelease(italic);

        CTFontRef native = italicFont(HGFontName(@"Helvetica Neue", face.unsignedIntegerValue));
        assert(CTFontGetSymbolicTraits(native) & kCTFontItalicTrait);
        assert(CTFontGetMatrix(native).c == 0);
        CFRelease(native);
    }
}
