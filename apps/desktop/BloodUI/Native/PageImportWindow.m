#import "InputView.h"
#import "PageWindow.h"
#import "R6Pages.h"

// Only an explicit selection in File > Open can start an import. A TXT
// attachment, Finder URL or drag and drop never reaches this path.
static BOOL importing;

BOOL pageImportActive(void) { return importing; }

NSOpenPanel *pageOpenPanel(BOOL workspace) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    NSMutableArray *types = [NSMutableArray arrayWithObjects:
        [UTType typeWithFilenameExtension:@"r6"], pageFileType(), UTTypePlainText, nil];
    UTType *package = [UTType typeWithFilenameExtension:@"r6workspace"];
    if (workspace && package) [types addObject:package];
    panel.allowedContentTypes = types;
    panel.message = @"UTF-8 텍스트(.txt)를 선택하면 새 대용량 문서로 변환합니다.";
    return panel;
}

static void startImport(NSWindow *window, NSURL *source, NSURL *target) {
    NSCAssert(importing, @"One active conversion owns this sheet");
    NSAlert *progress = [NSAlert new];
    progress.messageText = @"대용량 문서로 변환 중…";
    progress.informativeText = target.lastPathComponent;
    NSProgressIndicator *indicator = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 260, 14)];
    indicator.indeterminate = YES;
    [indicator startAnimation:nil];
    progress.accessoryView = indicator;
    [progress addButtonWithTitle:@"변환 중"].enabled = NO;
    [progress beginSheetModalForWindow:window completionHandler:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error = nil;
        BOOL ok = R6ImportPages(source, target, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            [indicator stopAnimation:nil];
            [window endSheet:progress.window];
            importing = NO;
            if (ok) openPageWindow(target);
            else [NSApp presentError:error];
        });
    });
}

BOOL handlePageImport(NSWindow *window, NSArray<NSURL *> *urls) {
    for (NSURL *url in urls) {
        if (![url.pathExtension.lowercaseString isEqualToString:@"txt"]) continue;
        if (importing || urls.count != 1) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"텍스트 파일은 한 번에 하나씩 변환할 수 있습니다.";
            [alert runModal];
            return YES;
        }
        if (!checkPagePath(url, YES)) return YES;
        importing = YES;
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.allowedContentTypes = @[pageFileType()];
        panel.prompt = @"새 문서로 변환";
        panel.message = @"새 파일 이름을 선택하세요. 원본과 기존 문서는 변경하지 않습니다.";
        panel.nameFieldStringValue = [url.lastPathComponent.stringByDeletingPathExtension
                                       stringByAppendingPathExtension:@"r6pages"];
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK || !checkPagePath(panel.URL, NO)) {
                importing = NO;
                return;
            }
            startImport(window, url, panel.URL);
        }];
        return YES;
    }
    return NO;
}
