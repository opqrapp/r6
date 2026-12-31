#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <assert.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"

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
    assert(hg_action(app, HGResize, 0, 0, 0, 0, 1600, 900, NULL, 0));
    assert(hg_action(app, HGNewDocument, collection, 0, 0, 0, 0, 0, NULL, 0));
    SEND(HGInsert, 0, 0, "첨부 조작 검사");
    KEY(HGNewline);
    NSURL *url = fixtureImage();
    const char *path = url.path.UTF8String;
    assert(hg_action(app, HGAttachFile, hg_query(app, HGDocument), 0, 0, 0, 0, 0, (const uint8_t *)path, strlen(path)));
    assert([NSFileManager.defaultManager removeItemAtURL:url error:nil]);
    assert(drawnWidth(app) == 190 && hg_query(app, HGLength) == 1);
    assert(hg_hover_image(app, CGRectGetMidX(picture), CGRectGetMidY(picture)));
    assert(hg_render(app, 1) && hg_hover_image(app, -1, -1));
    HIT(HGMouseDown);
    HIT(HGMouseUp);
    assert(hg_query(app, HGSelectionLength) == 1);
    double x = CGRectGetMaxX(picture) - 5, y = CGRectGetMidY(picture);
    SEND(HGMouseDown, x, y, "");
    SEND(HGDrag, x + 25, y, "");
    assert(drawnWidth(app) == 215 && !hg_query(app, HGDirty));
    KEY(HGCancel);
    assert(drawnWidth(app) == 190);
    SEND(HGMouseDown, x, y, "");
    SEND(HGDrag, x + 30, y, "");
    SEND(HGMouseUp, x + 30, y, "");
    assert(drawnWidth(app) == 220 && !hg_query(app, HGDirty));
    KEY(HGUndo);
    assert(drawnWidth(app) == 190);
    KEY(HGRedo);
    assert(drawnWidth(app) == 220);
    HIT(HGContextMenu);
    assert(hg_query(app, HGEffect) == HGEffectAttachmentMenu);
    KEY(HGClearEffect);
    KEY(HGImageCaption);
    assert(hg_query(app, HGField) == HGImageCaption);
    SEND(HGMark, 0, 0, "화");
    SEND(HGInsert, 0, 0, "화면 설명");
    KEY(HGNewline);
    assert(hg_query(app, HGField) == HGIdle && drawnWidth(app) == 220);
    HIT(HGMouseDown);
    HIT(HGMouseUp);
    assert(hg_query(app, HGPictureSelected));
    KEY(HGImageSettings);
    SEND(HGInsert, 0, 0, "화면 이름");
    assert(hg_action(app, HGTab, 0, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, HGField) == HGImageWidth);
    SEND(HGInsert, 0, 0, "481");
    assert(!hg_action(app, HGNewline, 0, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, HGField) == HGImageWidth);
    KEY(HGSelectAll);
    SEND(HGInsert, 0, 0, "245");
    assert(hg_action(app, HGTab, 0, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, HGField) == HGImageCaption);
    SEND(HGMark, 0, 0, "정");
    KEY(HGNewline);
    assert(hg_query(app, HGField) == HGImageCaption);
    SEND(HGInsert, 0, 0, "리");
    KEY(HGNewline);
    assert(hg_query(app, HGField) == HGIdle && drawnWidth(app) == 245);
    KEY(HGUndo);
    assert(drawnWidth(app) == 220);
    KEY(HGRedo);
    assert(drawnWidth(app) == 245);
    HIT(HGContextMenu);
    KEY(HGClearEffect);
    KEY(HGImageDescription);
    SEND(HGInsert, 0, 0, "취소할 이름");
    KEY(HGCancel);
    assert(hg_query(app, HGField) == HGIdle && drawnWidth(app) == 245);
    HIT(HGContextMenu);
    KEY(HGClearEffect);
    KEY(HGResetImageWidth);
    assert(drawnWidth(app) == 190 && !hg_query(app, HGDirty));
}
