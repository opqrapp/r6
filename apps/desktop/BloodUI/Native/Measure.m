#import <CoreText/CoreText.h>
#import "CaptionFaces.h"
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

static CFDictionaryRef attribute(CFStringRef key, CFTypeRef value) {
    const void *keys[] = { key };
    const void *values[] = { value };
    return CFDictionaryCreate(NULL, keys, values, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

// CoreText and the Metal atlas select the same PostScript face for every
// user family. No path is accepted as a font name.
NSString *HGFontName(NSString *family, uint64_t face) {
    if (face == 5) return @"NanumSquareNeo-bRg";
    if (face == 6) return @"NanumSquareNeo-cBd";
    if (face == 7) return @"NanumSquareNeo-dEb";
    if (!family.length || [family hasPrefix:@"."] || [family containsString:@"/"]) return nil;
    NSFontWeight weight = face == 12 || face == 3 ? NSFontWeightBold :
                          face == 1 ? NSFontWeightSemibold : NSFontWeightRegular;
    NSDictionary *traits = @{ NSFontWeightTrait: @(weight) };
    NSFontDescriptor *want = [NSFontDescriptor fontDescriptorWithFontAttributes:@{
        NSFontFamilyAttribute: family, NSFontTraitsAttribute: traits
    }];
    NSFontDescriptor *found = [want matchingFontDescriptorWithMandatoryKeys:[NSSet setWithObject:NSFontFamilyAttribute]];
    if (!found) return nil;
    if (face & 2) {
        NSFontDescriptor *italic = [found fontDescriptorWithSymbolicTraits:found.symbolicTraits | NSFontItalicTrait];
        found = [italic matchingFontDescriptorWithMandatoryKeys:[NSSet setWithObject:NSFontFamilyAttribute]] ?: found;
    }
    NSString *name = found.postscriptName;
    return [name containsString:@"/"] ? nil : name;
}

CTFontDescriptorRef HGCreateItalicDescriptor(NSString *name) {
    if (!name.length) return NULL;
    NSFont *font = [NSFont fontWithName:name size:18];
    if (!font) return NULL;
    CTFontRef base = (__bridge CTFontRef)font;
    CTFontDescriptorRef descriptor = CTFontCopyFontDescriptor(base);
    if (!descriptor || (CTFontGetSymbolicTraits(base) & kCTFontItalicTrait) || CTFontGetSlantAngle(base) != 0) {
        return descriptor;
    }
    // Match the preview tab shear without changing horizontal advances.
    CGAffineTransform shear = CGAffineTransformMake(1, 0, 0.22, 1, 0, 0);
    NSData *matrix = [NSData dataWithBytes:&shear length:sizeof(shear)];
    CFDictionaryRef attributes = attribute(kCTFontMatrixAttribute, (__bridge CFDataRef)matrix);
    CTFontDescriptorRef result = CTFontDescriptorCreateCopyWithAttributes(descriptor, attributes);
    CFRelease(attributes);
    CFRelease(descriptor);
    return result;
}

static NSString *familyName(const uint8_t *bytes, size_t length) {
    if (!bytes || !length || length > 512 || memchr(bytes, 0, length)) return nil;
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

// These host slots match the named UI3 faces in deskui/Components/Typography.
NSString *HGInterName(uint64_t face) {
    switch (face) {
        case HGInterRegular: return @"Inter-Regular";
        case HGInterMedium: return @"Inter-Medium";
        case HGInterSemiBold: return @"Inter-SemiBold";
        default: return nil;
    }
}

uint64_t HGCaptionWeight(uint64_t face) {
    switch (face) {
        case HGInterRegular: return 0;
        case HGInterMedium: return 14;
        case HGInterSemiBold: return 1;
        default: return face;
    }
}

// NanumSquareNeo has no Medium. Its Regular matches Inter Medium at 11 pt.
NSUInteger HGCaptionHangulFace(uint64_t face) {
    uint64_t weight = HGCaptionWeight(face);
    return weight == 12 ? 7 : weight == 0 || face == HGInterMedium ? 5 : 6;
}

// Use the same cascading descriptor for Metal captions and their hit boxes.
NSFont *HGCaptionFont(double size, uint64_t face) {
    NSString *inter = HGInterName(face);
    NSUInteger fallback = HGCaptionHangulFace(face);
    face = HGCaptionWeight(face);
    NSFontWeight weight = face == 1 ? NSFontWeightSemibold : face == 12 ? NSFontWeightBold :
                          face == 14 ? NSFontWeightMedium : NSFontWeightRegular;
    NSFont *base = inter ? [NSFont fontWithName:inter size:size] : nil;
    if (!base) base = [NSFont systemFontOfSize:size weight:weight];
    NSFont *korean = [NSFont fontWithName:HGFontName(nil, fallback) size:size];
    if (!korean) return base;
    NSFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        NSFontCascadeListAttribute: @[korean.fontDescriptor]
    }];
    return [NSFont fontWithDescriptor:descriptor size:size] ?: base;
}

double hg_os_caption_width(const uint8_t *bytes, size_t length, double size, uint64_t face) {
    @autoreleasepool {
        if (!length || length > 4096 || !bytes || !(size > 0 && size <= 256)) return 0;
        NSString *title = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
        return [title sizeWithAttributes:@{ NSFontAttributeName: HGCaptionFont(size, face) }].width;
    }
}

bool hg_os_hangul(const uint8_t *bytes, size_t length) {
    @autoreleasepool {
        if (![NSFont fontWithName:HGFontName(nil, 5) size:18]) return false;
        if (!length) return true;
        NSString *primary = HGFontName(familyName(bytes, length), 0);
        if (!primary) return true;
        CTFontRef font = CTFontCreateWithName((__bridge CFStringRef)primary, 18, NULL);
        UniChar sample = 0xd55c;
        CGGlyph glyph;
        bool supports = CTFontGetGlyphsForCharacters(font, &sample, &glyph, 1);
        CFRelease(font);
        return !supports;
    }
}

// Match the regular system face and optical size used by Blood's glyph atlas.
static CTFontRef systemFace(double size, uint64_t face, NSString *family) {
    if (face == 4) {
        NSFont *mono = [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
        return (__bridge_retained CTFontRef)mono;
    }
    NSString *name = HGFontName(family, face);
    if (name.length) return CTFontCreateWithName((__bridge CFStringRef)name, size, NULL);
    if (face == 2) return CTFontCreateWithName(CFSTR("Helvetica-Oblique"), size, NULL);
    if (face == 3) return CTFontCreateWithName(CFSTR("Helvetica-BoldOblique"), size, NULL);
    CTFontRef base = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size, NULL);
    if (!base) return CTFontCreateWithName(CFSTR("Helvetica"), size, NULL);
    CTFontDescriptorRef original = CTFontCopyFontDescriptor(base);
    CFNumberRef optical = CFNumberCreate(NULL, kCFNumberDoubleType, &size);
    CFDictionaryRef attributes = attribute(kCTFontOpticalSizeAttribute, optical);
    CTFontDescriptorRef descriptor = CTFontDescriptorCreateCopyWithAttributes(original, attributes);
    if (face == 1 || face == 12) {
        double bold = face == 12 ? NSFontWeightBold : NSFontWeightSemibold;
        CFNumberRef weight = CFNumberCreate(NULL, kCFNumberDoubleType, &bold);
        CFDictionaryRef traits = attribute(kCTFontWeightTrait, weight);
        CFDictionaryRef options = attribute(kCTFontTraitsAttribute, traits);
        CTFontDescriptorRef weighted = CTFontDescriptorCreateCopyWithAttributes(descriptor, options);
        CFRelease(descriptor);
        descriptor = weighted;
        CFRelease(options);
        CFRelease(traits);
        CFRelease(weight);
    }
    CTFontRef result = CTFontCreateWithFontDescriptor(descriptor, size, NULL);
    CFRelease(descriptor);
    CFRelease(attributes);
    CFRelease(optical);
    CFRelease(original);
    CFRelease(base);
    return result;
}

// One layout pass has one family. Reuse CoreText's glyph metrics only within
// that pass, so the next pass sees font changes and nested passes are isolated.
enum { FaceCount = 13 };
typedef struct {
    CFStringRef family;
    CTFontRef fonts[FaceCount];
    double sizes[FaceCount];
} MeasurementFonts;

uint64_t hg_os_open_fonts(const uint8_t *name, size_t nameLength) {
    MeasurementFonts *set = calloc(1, sizeof(*set));
    if (!set) return 0;
    set->family = (__bridge_retained CFStringRef)familyName(name, nameLength);
    return (uintptr_t)set;
}

void hg_os_close_fonts(uint64_t handle) {
    MeasurementFonts *set = (MeasurementFonts *)(uintptr_t)handle;
    if (!set) return;
    for (size_t i = 0; i < FaceCount; ++i) {
        if (set->fonts[i]) CFRelease(set->fonts[i]);
    }
    if (set->family) CFRelease(set->family);
    free(set);
}

static CTFontRef measureFace(MeasurementFonts *set, double size, uint64_t face) {
    assert(face < FaceCount);
    if (!set->fonts[face] || set->sizes[face] != size) {
        if (set->fonts[face]) CFRelease(set->fonts[face]);
        set->fonts[face] = systemFace(size, face, (__bridge NSString *)set->family);
        set->sizes[face] = size;
    }
    return set->fonts[face];
}

// CoreText places the placeholder and wraps it as a unit. Blood decides
// both the requested width and the final line height.
static CGFloat imageWidth(void *context) { return (CGFloat)(uintptr_t)context; }
static CGFloat imageMetric(void *context) { (void)context; return 0; }
static void imageRelease(void *context) { (void)context; }

// Blood owns the typesetter only while measuring one non-empty paragraph.
uint64_t hg_os_shape(uint64_t handle, const uint8_t *bytes, size_t count, double size, uint64_t face,
                     const uint64_t *spans, size_t spanCount,
                     const uint64_t *images, size_t imageCount,
                     const uint64_t *gaps, size_t gapCount, double indent) {
    if (gapCount % 2 || (gapCount && !gaps) || !isfinite(indent) || indent < 0) return 0;
    if (imageCount % 2 || (imageCount && !images)) return 0;
    MeasurementFonts *set = (MeasurementFonts *)(uintptr_t)handle;
    if (!set) return 0;
    if ((face > 4 && face != 12) || spanCount % 3 != 0 || (spanCount && !spans)) return 0;
    if (!bytes || count == 0 || count > INTPTR_MAX || !(size > 0)) return 0;
    CFStringRef string = CFStringCreateWithBytes(NULL, bytes, (CFIndex)count,
                                                kCFStringEncodingUTF8, false);
    if (!string) return 0;
    CTFontRef font = measureFace(set, size, face);
    CFDictionaryRef attributes = attribute(kCTFontAttributeName, font);
    CFMutableAttributedStringRef text = CFAttributedStringCreateMutable(NULL, 0);
    CFAttributedStringReplaceString(text, CFRangeMake(0, 0), string);
    uint64_t length = CFStringGetLength(string);
    CFAttributedStringSetAttributes(text, CFRangeMake(0, (CFIndex)length), attributes, true);
    CTTypesetterRef typesetter = NULL;
    for (size_t i = 0; i < spanCount; i += 3) {
        uint64_t start = spans[i], len = spans[i + 1], override = spans[i + 2];
        if (start > length || len > length - start || (override > 7 && override != 12)) goto cleanup;
        CTFontRef variant = measureFace(set, override == 4 ? size * 0.9 : size, override);
        CFAttributedStringSetAttribute(text, CFRangeMake((CFIndex)start, (CFIndex)len),
                                       kCTFontAttributeName, variant);
    }
    for (size_t i = 0; i < gapCount; i += 2) {
        uint64_t offset = gaps[i], width = gaps[i + 1];
        if (offset >= length || width < 16 || width > 30) goto cleanup;
        CFRange cluster = CFStringGetRangeOfComposedCharactersAtIndex(string, (CFIndex)offset);
        CFAttributedStringSetAttribute(text, cluster, kCTKernAttributeName, (__bridge CFNumberRef)@(width));
    }
    if (memchr(bytes, '\t', count)) {
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        CGFloat step = face == 4 ? [@"    " sizeWithAttributes:@{NSFontAttributeName:(__bridge NSFont *)font}].width : 28;
        style.defaultTabInterval = step;
        CGFloat first = face == 4 ? step : step - fmod(indent, step);
        style.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:first options:@{}]];
        CFAttributedStringSetAttribute(text, CFRangeMake(0, (CFIndex)length),
                                       kCTParagraphStyleAttributeName, (__bridge CFTypeRef)style);
    }
    CTRunDelegateCallbacks callbacks = {
        kCTRunDelegateCurrentVersion, imageRelease, imageMetric, imageMetric, imageWidth
    };
    for (size_t i = 0; i < imageCount; i += 2) {
        uint64_t offset = images[i], width = images[i + 1];
        if (offset >= length || !width || width > 480 || CFStringGetCharacterAtIndex(string, offset) != 0xfffc) {
            goto cleanup;
        }
        CTRunDelegateRef delegate = CTRunDelegateCreate(&callbacks, (void *)(uintptr_t)width);
        if (!delegate) goto cleanup;
        CFAttributedStringSetAttribute(text, CFRangeMake(offset, 1), kCTRunDelegateAttributeName, delegate);
        CFRelease(delegate);
    }
    typesetter = CTTypesetterCreateWithAttributedString(text);
cleanup:
    CFRelease(text);
    CFRelease(attributes);
    CFRelease(string);
    return (uintptr_t)typesetter;
}

uint64_t hg_os_suggest(uint64_t handle, uint64_t start, double width, bool code) {
    if (!handle || start > INTPTR_MAX) return 0;
    CFIndex n = code ? CTTypesetterSuggestClusterBreak((CTTypesetterRef)handle, (CFIndex)start, width)
                     : CTTypesetterSuggestLineBreak((CTTypesetterRef)handle, (CFIndex)start, width);
    return n > 0 ? (uint64_t)n : 0;
}

bool hg_os_offsets(uint64_t handle, uint64_t start, double *positions, size_t count) {
    if (!handle || !positions || count < 2 || start > INTPTR_MAX ||
        count - 1 > INTPTR_MAX - start) return false;
    CFRange range = CFRangeMake((CFIndex)start, (CFIndex)count - 1);
    CTLineRef line = CTTypesetterCreateLine((CTTypesetterRef)handle, range);
    if (!line) return false;
    for (size_t i = 0; i < count; ++i) {
        positions[i] = CTLineGetOffsetForStringIndex(line, range.location + (CFIndex)i, NULL);
    }
    CFRelease(line);
    return true;
}

void hg_os_release(uint64_t handle) {
    if (handle) CFRelease((CTTypesetterRef)handle);
}

// A leading U+FEFF here is document content. Keep it away from the UTF-8
// decoder's BOM position so all original UTF-16 offsets survive decoding.
static NSString *documentSearchString(const uint8_t *bytes, size_t length) {
    if (length < 3 || bytes[0] != 0xef || bytes[1] != 0xbb || bytes[2] != 0xbf) {
        return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    }
    if (length >= INTPTR_MAX) return nil;
    NSMutableData *data = [NSMutableData dataWithCapacity:length + 1];
    [data appendBytes:" " length:1];
    [data appendBytes:bytes length:length];
    NSString *prefixed = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return [prefixed substringFromIndex:1];
}

// NSString returns offsets in the original UTF-16 string, including when a
// decomposed syllable matches a composed query. Report required buffer slots.
uint64_t hg_os_document_ranges(const uint8_t *bytes, size_t n, const uint8_t *term, size_t m,
                               uint64_t resume, uint64_t *ranges, size_t capacity) {
    if (!bytes || !term || !ranges || !n || !m || n > INTPTR_MAX || m > INTPTR_MAX) return 0;
    @autoreleasepool {
        NSString *text = documentSearchString(bytes, n);
        NSString *query = documentSearchString(term, m);
        if (!text || !query) return 0;
        NSUInteger start = 0;
        NSUInteger previousEnd = 0;
        size_t used = 0;
        while (start < text.length) {
            NSRange hit = [text rangeOfString:query options:NSCaseInsensitiveSearch
                                        range:NSMakeRange(start, text.length - start)];
            if (hit.location == NSNotFound || !hit.length) break;
            NSRange whole = [text rangeOfComposedCharacterSequencesForRange:hit];
            if (!NSEqualRanges(hit, whole)) {
                start = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:hit.location]);
                continue;
            }
            // A hit straddling the replacement end is provisional. Keep
            // it only if the first match after the edit does not overlap.
            if (hit.location < previousEnd) used -= 2;
            if (used + 2 <= capacity) {
                ranges[used] = hit.location;
                ranges[used + 1] = hit.length;
            }
            used += 2;
            previousEnd = NSMaxRange(hit);
            start = hit.location < resume && resume < previousEnd ? resume : previousEnd;
        }
        return used;
    }
}

bool hg_os_equivalent(const uint8_t *a, size_t n, const uint8_t *b, size_t m) {
    if (!a || !b || !n || !m || n > INTPTR_MAX || m > INTPTR_MAX) return false;
    CFStringRef lhs = CFStringCreateWithBytes(NULL, a, (CFIndex)n, kCFStringEncodingUTF8, false);
    CFStringRef rhs = CFStringCreateWithBytes(NULL, b, (CFIndex)m, kCFStringEncodingUTF8, false);
    bool equal = lhs && rhs && CFStringCompare(lhs, rhs, kCFCompareNonliteral) == kCFCompareEqualTo;
    if (lhs) CFRelease(lhs);
    if (rhs) CFRelease(rhs);
    return equal;
}

// Return macOS linguistic boundaries in the same UTF-16 units as the IME.
// Blood owns the selection, paragraph clipping and expansion history.
bool hg_os_boundary(const uint8_t *bytes, size_t count, uint64_t start, uint64_t length,
                    bool sentences, uint64_t *range, size_t capacity) {
    if (!bytes || !count || !range || capacity < 2 || count > INTPTR_MAX) return false;
    NSString *text = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    if (!text || start > text.length || length > text.length - start) return false;
    NSRange requested = NSMakeRange(start, length);
    NSRange whole = NSMakeRange(0, text.length);
    __block NSRange result = requested;
    NSStringEnumerationOptions units = sentences ? NSStringEnumerationBySentences : NSStringEnumerationByWords;
    [text enumerateSubstringsInRange:whole options:units | NSStringEnumerationSubstringNotRequired
                         usingBlock:^(__unused NSString *substring, NSRange part, NSRange enclosing, BOOL *stop) {
        NSRange scope = sentences ? enclosing : part;
        if (scope.location > NSMaxRange(requested)) { *stop = YES; return; }
        if (length ? NSIntersectionRange(scope, requested).length != 0 :
            (NSLocationInRange(start, scope) || (start == whole.length && start == NSMaxRange(scope)))) {
            result = NSUnionRange(result, part);
        }
    }];
    if (result.length == 0) {
        result = [text rangeOfComposedCharacterSequenceAtIndex:MIN(start, whole.length - 1)];
    }
    range[0] = result.location;
    range[1] = result.length;
    return true;
}
