#import "SessionSheets.h"
#import "InputView.h"
#import <Quartz/Quartz.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

extern void *dp_finish_preview(const void *file, const void *target);
static char previewKey;

void finishAttachment(NSURL *file, NSURL *target) {
    NSError *error = CFBridgingRelease(dp_finish_preview((__bridge void *)file, (__bridge void *)target));
    if (target && error) [NSApp presentError:error];
}

void saveAttachment(HGInputView *view, NSURL *file) {
    if (!view.window || !hg_query(view.handle, HGReady)) {
        finishAttachment(file, nil);
        return;
    }
    NSSavePanel *panel = NSSavePanel.savePanel;
    panel.nameFieldStringValue = file.lastPathComponent;
    HGPresentSessionSheet(view, panel, ^(NSModalResponse result) {
        finishAttachment(file, result == NSModalResponseOK ? panel.URL : nil);
    });
}

void previewAttachment(HGInputView *view, NSURL *url) {
    if (!view.window || hg_query(view.sessionHandle, HGReady) != 1 || objc_getAssociatedObject(view, &previewKey)) {
        finishAttachment(url, nil);
        return;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = url.lastPathComponent;
    NSRect rect = NSMakeRect(0, 0, 550, 390);
    if ([[UTType typeWithFilenameExtension:url.pathExtension] conformsToType:UTTypeImage]) {
        NSRect screen = (view.window.screen ?: NSScreen.mainScreen).visibleFrame;
        rect.size = NSMakeSize(MIN(1080, screen.size.width * 0.8), MIN(960, screen.size.height * 0.7));
    }
    QLPreviewView *preview = [[QLPreviewView alloc] initWithFrame:rect style:QLPreviewViewStyleNormal];
    preview.previewItem = url;
    alert.accessoryView = preview;
    [alert addButtonWithTitle:@"닫기"].keyEquivalent = @"\e";
#ifndef R6_RELEASE
    if (!dp_find_example_active())
#endif
    [alert addButtonWithTitle:@"사본 저장…"];
    objc_setAssociatedObject(view, &previewKey, alert, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    HGPresentSessionSheet(view, alert, ^(NSModalResponse result) {
        [preview close];
        if (objc_getAssociatedObject(view, &previewKey) == alert)
            objc_setAssociatedObject(view, &previewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (result == NSAlertSecondButtonReturn) saveAttachment(view, url);
        else finishAttachment(url, nil);
    });
}

void clearPreview(HGInputView *view) {
    NSAlert *alert = objc_getAssociatedObject(view, &previewKey);
    if (alert && view.window.attachedSheet == alert.window)
        [view.window endSheet:alert.window returnCode:NSModalResponseCancel];
}
