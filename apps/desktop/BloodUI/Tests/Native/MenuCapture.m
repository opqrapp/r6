#import "InputView.h"
#import <assert.h>

@interface HGInputView (MenuCapture)
- (BOOL)saveCheckFrame:(NSString *)path;
@end

static NSDictionary *control(HGInputView *view, HGAction op, NSString *label) {
    NSData *json = [[view textForKey:HGTextControls] dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    for (NSDictionary *row in rows) {
        if ([row[@"op"] unsignedLongLongValue] != op) continue;
        if (!label || [row[@"label"] isEqualToString:label]) return row;
    }
    fprintf(stderr, "화면에 없는 항목 %llu %s\n", op, label.UTF8String ?: "");
    abort();
}

static void press(HGInputView *view, NSDictionary *row, BOOL context) {
    assert([row[@"enabled"] boolValue]);
    HGEvent event = {
        .op = context ? HGContextMenu : HGMouseDown, .a = 1,
        .x = [row[@"x"] doubleValue] + [row[@"w"] doubleValue] * 0.5,
        .y = [row[@"y"] doubleValue] + [row[@"h"] doubleValue] * 0.5
    };
    assert([view send:event text:nil]);
    if (context) return;
    event.op = HGMouseUp;
    assert([view send:event text:nil]);
}

// Change only the isolated host's appearance. A setting command would close the menu.
static void capturePair(HGInputView *view, NSString *directory, NSString *scene) {
    for (NSString *mode in @[@"light", @"dark"]) {
        @autoreleasepool {
            [NSUserDefaults.standardUserDefaults setObject:mode forKey:@"r6.appearanceMode"];
            NSString *file = [NSString stringWithFormat:@"%@-%@", scene, mode];
            NSString *base = [directory stringByAppendingPathComponent:file];
            NSString *png = [base stringByAppendingPathExtension:@"png"];
            BOOL saved = NO;
            for (unsigned i = 0; i < 15 && !saved; ++i) {
                if (i) [NSThread sleepForTimeInterval:0.05];
                saved = [view saveCheckFrame:png];
            }
            assert(saved && hg_query(view.handle, HGNight) == [mode isEqualToString:@"dark"]);
            NSString *json = [base stringByAppendingPathExtension:@"json"];
            assert([[view textForKey:HGTextControls] writeToFile:json atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        }
    }
}

static void captureFilter(HGInputView *view, NSString *directory, NSString *scene,
                          NSString *button, NSString *checked, NSString *next) {
    NSString *term = [view textForKey:HGTextBody];
    NSRange selection = view.selectedRange;
    press(view, control(view, HGFindOption, button), NO);
    assert(hg_pane_menu_state(view.handle));
    assert([control(view, HGPaneItem, checked)[@"focused"] boolValue]);
    assert(([view send:(HGEvent){.op = HGVisualMove, .a = HGVisualDown} text:nil]));
    NSDictionary *original = control(view, HGPaneItem, checked);
    NSDictionary *target = control(view, HGPaneItem, next);
    assert([original[@"checked"] boolValue] && [original[@"selected"] boolValue] && ![original[@"focused"] boolValue]);
    assert(![target[@"selected"] boolValue] && [target[@"focused"] boolValue]);
    capturePair(view, directory, scene);
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);
    assert(!hg_pane_menu_state(view.handle) && hg_query(view.handle, HGField) == HGSearch);
    assert(NSEqualRanges(selection, view.selectedRange) && [[view textForKey:HGTextBody] isEqual:term]);
}

static void captureStyles(HGInputView *view, NSString *directory) {
    NSRange selection = view.selectedRange;
    assert(selection.length);
    capturePair(view, directory, @"format");
    press(view, control(view, HGFormatMenu, nil), NO);
    control(view, HGSetStyle, @"제목 6");
    capturePair(view, directory, @"styles");
    NSSize size = view.bounds.size;
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);
    assert(([view send:(HGEvent){.op = HGSplitPane, .a = HGPaneDown} text:nil]));
    // 40 pt title and 29 pt rail leave 315 pt for two 150 pt panes and a divider.
    [view.window setContentSize:NSMakeSize(760, 384)];
    assert(([view send:(HGEvent){.op = HGSelect, .a = selection.location, .b = selection.length} text:nil]));
    press(view, control(view, HGFormatMenu, nil), NO);
    capturePair(view, directory, @"styles-narrow");
    control(view, HGNextChoice, @"다음 서식");
    assert(([view send:(HGEvent){.op = HGControlKey, .a = HGControlLast} text:nil]));
    assert([control(view, HGSetStyle, @"완료")[@"focused"] boolValue]);
    capturePair(view, directory, @"styles-last");
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);
    assert([control(view, HGFormatMenu, nil)[@"focused"] boolValue]);
    assert(NSEqualRanges(selection, view.selectedRange));
    [view.window setContentSize:size];
    assert([view send:(HGEvent){.op = HGCloseTab} text:nil]);
}

// R6_UI3_CAPTURE="$PWD/output/ui3" ./script/ui-native checks --panes --no-motion
void captureMenus(HGInputView *view, NSString *directory) {
    assert([[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES
                                                     attributes:nil error:nil]);
    if (hg_query(view.handle, HGMotionEnabled)) {
        assert(([view send:(HGEvent){.op = HGSetting, .a = HGSettingMotion} text:nil]));
    }
    assert(!hg_query(view.handle, HGMotionEnabled));
    uint64_t tab = hg_query(view.handle, HGCurrentTab);
    uint64_t document = hg_query(view.handle, HGDocument);
    assert([view send:(HGEvent){.op = HGMoreMenu} text:nil]);
    assert(hg_pane_menu_state(view.handle));
    capturePair(view, directory, @"menu");
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);

    assert(([view send:(HGEvent){.op = HGSidebar, .a = HGToolSpaces, .b = HGPanelShow} text:nil]));
    press(view, control(view, HGOpenDocument, nil), YES);
    control(view, HGPaneItem, @"열기");
    capturePair(view, directory, @"explorer-menu");
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);
    assert(!hg_pane_menu_state(view.handle) && hg_query(view.handle, HGDocument) == document);
    assert(hg_query(view.handle, HGCurrentTab) == tab);

    assert([view send:(HGEvent){.op = HGSearch} text:nil]);
    [view insertText:@"노트 검색" replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(([view send:(HGEvent){.op = HGSelect, .a = 1, .b = 2} text:nil]));
    captureFilter(view, directory, @"search-scope", @"검색 범위, 모든 공간", @"모든 공간", @"현재 문서");
    captureFilter(view, directory, @"search-options", @"검색 필터", @"모든 유형", @"본문");
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);
    assert(!hg_query(view.handle, HGField) && hg_query(view.handle, HGCurrentTab) == tab);

    assert(([view send:(HGEvent){.op = HGSidebar, .a = HGToolSpaces, .b = HGPanelHide} text:nil]));
    [view insertText:@"노트에 서식을 적용해 보세요." replacementRange:NSMakeRange(NSNotFound, 0)];
    assert(([view send:(HGEvent){.op = HGSelect, .a = 4, .b = 3} text:nil]));
    captureStyles(view, directory);
    assert(([view send:(HGEvent){.op = HGSelect, .a = 0} text:nil]));
    assert(([view send:(HGEvent){.op = HGSetStyle, .a = HGStyleCodeBlock} text:nil]));
    assert([view send:(HGEvent){.op = HGLanguages} text:nil]);
    NSDictionary *plain = control(view, HGPaneItem, @"일반 텍스트");
    assert([plain[@"selected"] boolValue] && [plain[@"w"] doubleValue] == 192.0);
    capturePair(view, directory, @"languages");
    assert([view send:(HGEvent){.op = HGCancel} text:nil]);
    assert(!hg_pane_menu_state(view.handle) && hg_query(view.handle, HGCurrentTab) == tab);
}
