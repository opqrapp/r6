// Decode the packaged artwork and typefaces without creating a window.
#import "../Resources/DeskUIIconMask.h"
#import "../Resources/UI3Cursors.h"
#include <assert.h>

static void checkMask(NSString *name) {
    uint8_t rgba[48 * 48 * 4] = {};
    size_t side = DeskUIIconMask(name, 0x0d99ff, rgba, sizeof(rgba));
    assert(side == ([name hasPrefix:@"icon.16."] ? 32 : 48));
    bool solid = false, clear = false;
    for (size_t i = 0; i < side * side * 4; i += 4) {
        assert(rgba[i] == 13 && rgba[i + 1] == 153 && rgba[i + 2] == 255);
        solid |= rgba[i + 3] != 0;
        clear |= rgba[i + 3] == 0;
    }
    assert(solid && clear);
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
        assert(keys.count == 64);
        for (NSString *data in @[deskui_cursor_black, deskui_cursor_click, deskui_cursor_text,
                                 deskui_cursor_resize, deskui_cursor_resize_v, deskui_cursor_hand_new,
                                 deskui_cursor_hand_press, deskui_cursor_not_allowed, deskui_cursor_duplicate]) {
            NSData *png = [[NSData alloc] initWithBase64EncodedString:data options:0];
            NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:png];
            assert(rep.pixelsWide == 64 && rep.pixelsHigh == 64 && rep.hasAlpha);
        }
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
        puts("UI3 assets passed (64 masks, 9 cursors, 3 fonts)");
    }
}
