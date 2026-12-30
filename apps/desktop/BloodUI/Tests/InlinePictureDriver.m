#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <assert.h>
#import "outline.h"

// No window, Metal device, event loop or pasteboard. Inspect the commands
// sent to the test surface and feed their coordinates back into Blood.
static CGRect picture;

void record_picture(double x, double y, double w, double h) {
    picture = CGRectMake(x, y, w, h);
}

static NSURL *fixtureImage(void) {
    NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
                  URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"png"]];
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, 400, 200, 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    assert(context);
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL);
    assert(image && out);
    CGImageDestinationAddImage(out, image, NULL);
    assert(CGImageDestinationFinalize(out));
    CGImageRelease(image);
    CFRelease(out);
    return url;
}

static double drawnWidth(uint64_t app) {
    picture = CGRectZero;
    assert(hg_render(app, 1));
    assert(picture.size.width > 0 && picture.size.height == picture.size.width * 0.5);
    return picture.size.width;
}

#define SEND(op, x, y, text) assert(hg_action(app, op, 1, 0, UINT64_MAX, 0, x, y, (const uint8_t *)(text), strlen(text)))
#define KEY(op) SEND(op, 0, 0, "")
#define HIT(op) SEND(op, CGRectGetMidX(picture), CGRectGetMidY(picture), "")

void test_picture_events(uint64_t app, uint64_t collection) {
    // Leave room for the full image width with two sidebars and split panes.
    assert(hg_action(app, 16, 0, 0, 0, 0, 1600, 900, NULL, 0));
    assert(hg_action(app, 115, collection, 0, 0, 0, 0, 0, NULL, 0));
    SEND(3, 0, 0, "첨부 조작 검사");
    KEY(8);
    NSURL *url = fixtureImage();
    const char *path = url.path.UTF8String;
    assert(hg_action(app, 186, hg_query(app, 9), 0, 0, 0, 0, 0, (const uint8_t *)path, strlen(path)));
    assert([NSFileManager.defaultManager removeItemAtURL:url error:nil]);
    assert(drawnWidth(app) == 190 && hg_query(app, 6) == 1);
    assert(hg_hover_image(app, CGRectGetMidX(picture), CGRectGetMidY(picture)));
    assert(hg_render(app, 1) && hg_hover_image(app, -1, -1));
    HIT(20);
    HIT(22);
    assert(hg_query(app, 1) == 1);
    double x = CGRectGetMaxX(picture) - 5, y = CGRectGetMidY(picture);
    SEND(20, x, y, "");
    SEND(21, x + 25, y, "");
    assert(drawnWidth(app) == 215 && !hg_query(app, 11));
    KEY(5);
    assert(drawnWidth(app) == 190);
    SEND(20, x, y, "");
    SEND(21, x + 30, y, "");
    SEND(22, x + 30, y, "");
    assert(drawnWidth(app) == 220 && !hg_query(app, 11));
    KEY(6);
    assert(drawnWidth(app) == 190);
    KEY(7);
    assert(drawnWidth(app) == 220);
    HIT(36);
    assert(hg_query(app, 12) == 205);
    KEY(34);
    KEY(296);
    assert(hg_query(app, 13) == 296);
    SEND(2, 0, 0, "화");
    SEND(3, 0, 0, "화면 설명");
    KEY(8);
    assert(hg_query(app, 13) == 0 && drawnWidth(app) == 220);
    HIT(20);
    HIT(22);
    assert(hg_query(app, 33));
    KEY(621);
    SEND(3, 0, 0, "화면 이름");
    assert(hg_action(app, 24, 0, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, 13) == 295);
    SEND(3, 0, 0, "481");
    assert(!hg_action(app, 8, 0, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, 13) == 295);
    KEY(15);
    SEND(3, 0, 0, "245");
    assert(hg_action(app, 24, 0, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, 13) == 296);
    SEND(2, 0, 0, "정");
    KEY(8);
    assert(hg_query(app, 13) == 296);
    SEND(3, 0, 0, "리");
    KEY(8);
    assert(hg_query(app, 13) == 0 && drawnWidth(app) == 245);
    KEY(6);
    assert(drawnWidth(app) == 220);
    KEY(7);
    assert(drawnWidth(app) == 245);
    HIT(36);
    KEY(34);
    KEY(297);
    SEND(3, 0, 0, "취소할 이름");
    KEY(5);
    assert(hg_query(app, 13) == 0 && drawnWidth(app) == 245);
    HIT(36);
    KEY(34);
    KEY(298);
    assert(drawnWidth(app) == 190 && !hg_query(app, 11));
}
