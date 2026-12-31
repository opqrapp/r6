// Decode the packaged artwork and typefaces without creating a window.
#import "../Resources/DeskUIIconMask.h"
#include <assert.h>

static size_t checkMask(NSString *name) {
    uint8_t rgba[48 * 48 * 4] = {};
    size_t side = DeskUIIconMask(name, 0x0d99ff, rgba, sizeof(rgba));
    assert(side == ([name hasPrefix:@"icon.16."] ? 32 : 48));
    size_t ink = 0;
    bool clear = false;
    for (size_t i = 0; i < side * side * 4; i += 4) {
        assert(rgba[i] == 13 && rgba[i + 1] == 153 && rgba[i + 2] == 255);
        ink += rgba[i + 3];
        clear |= rgba[i + 3] == 0;
    }
    assert(ink > side * 255 && clear);
    return ink;
}

int main(void) {
    @autoreleasepool {
        NSString *source = [NSString stringWithContentsOfFile:@"kit/Icons/icons.blood"
                                                   encoding:NSUTF8StringEncoding error:nil];
        NSMutableSet *keys = [NSMutableSet set];
        for (NSString *part in [source componentsSeparatedByString:@"\""]) {
            if (![part hasPrefix:@"icon."]) continue;
            checkMask(part);
            [keys addObject:part];
        }
        assert(keys.count == 76);
        NSData *json = [NSData dataWithContentsOfFile:@"Resources/Hugeicons.json"];
        NSDictionary *catalog = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
        assert(catalog.count == DeskUIIconCatalog().count);
        for (NSString *key in catalog) {
            checkMask(key);
            if ([key hasPrefix:@"icon."]) assert([keys containsObject:key]);
        }
        for (NSString *key in @[@"doc.text", @"star", @"pin", @"tray", @"person", @"checkmark.circle"]) {
            assert(checkMask([key stringByAppendingString:@".fill"]) > checkMask(key));
        }
        assert(![DeskUIIconPNG(@"rectangle.stack") isEqual:DeskUIIconPNG(@"folder")]);
        assert(DeskUIIconTemplate(@"rectangle.stack.badge.plus").isTemplate);
        assert(DeskUIIconTemplate(@"unknown.icon") == nil);
        uint8_t tiny[4] = {};
        assert(!DeskUIIconMask(@"doc.text", 0, tiny, sizeof(tiny)));
        for (NSString *name in @[@"Inter-Regular", @"Inter-Medium", @"Inter-SemiBold"]) {
            NSString *path = [NSString stringWithFormat:@"Resources/Inter/%@.ttf", name];
            CGDataProviderRef file = CGDataProviderCreateWithFilename(path.fileSystemRepresentation);
            assert(file);
            CGFontRef font = CGFontCreateWithDataProvider(file);
            assert(font);
            NSString *actual = CFBridgingRelease(CGFontCopyPostScriptName(font));
            assert([actual isEqualToString:name]);
            CGFontRelease(font);
            CGDataProviderRelease(file);
        }
        printf("Desk UI assets passed (%lu Hugeicons keys, 3 fonts)\n", (unsigned long)catalog.count);
    }
}
