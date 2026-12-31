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

// Measure the visible shape at 50% coverage, excluding UI3's optical insets.
static void checkInk(NSString *name, CGFloat width, CGFloat height) {
    uint8_t rgba[48 * 48 * 4] = {};
    size_t side = DeskUIIconMask(name, 0x0d99ff, rgba, sizeof(rgba));
    CGRect bounds = CGRectNull;
    for (size_t y = 0; y < side; ++y) {
        for (size_t x = 0; x < side; ++x) {
            if (rgba[(y * side + x) * 4 + 3] >= 128) {
                bounds = CGRectUnion(bounds, CGRectMake(x, y, 1, 1));
            }
        }
    }
    assert(bounds.size.width == width * 2 && bounds.size.height == height * 2);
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
        checkInk(@"icon.16.plus", 12, 12);
        checkInk(@"icon.24.star.small", 16, 15.5);
        checkInk(@"icon.24.settings.small", 13, 14);
        checkInk(@"icon.24.approved.checkmark", 14, 14);
        checkInk(@"icon.24.pencil.small", 14, 14);
        checkInk(@"icon.24.search.small", 13, 13);
        checkInk(@"icon.24.comment.small", 12, 12);
        checkInk(@"icon.24.bold", 9, 12);
        checkInk(@"icon.24.italic", 8, 12);
        checkInk(@"icon.24.strike-through-false", 14, 13);
        checkInk(@"icon.24.codeSnippet", 16, 10);
        checkInk(@"icon.24.number-list", 12, 11);
        checkInk(@"icon.24.code-block.small", 12, 12);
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
        puts("UI3 assets passed (76 masks, 9 cursors, 3 fonts)");
    }
}
