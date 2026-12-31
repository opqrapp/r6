#import <Foundation/Foundation.h>
#import <Carbon/Carbon.h>
#import "outline.h"
#import "../Metal/HGOverlay.h"
#import "ShortcutInput.h"
#import "UIStyle.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import <assert.h>
#import <math.h>

extern void clickPart(uint64_t handle, HGAction op, NSInteger arg);
extern uint64_t test_control_events(uint64_t app);
extern void test_selection_toolbar(uint64_t app);
extern void test_shortcut_prompt_dock(uint64_t app);
extern void test_document_events(uint64_t app, uint64_t collection);
extern void record_picture(double x, double y, double w, double h);
extern uint64_t test_init(void);
extern bool test_open_outline(uint64_t, const uint8_t *, size_t);
extern void dp_close_file(uint64_t);
extern void test_cleanup(void);
extern bool test_saved_autosave(uint64_t id);
extern uint64_t dp_shortcut_revision(void);
extern uint64_t dp_shortcut_read(uint8_t *out, size_t capacity);
extern uint64_t dp_shortcut_save(uint64_t expected, const uint8_t *bytes, size_t length);
static uint64_t app;
static size_t labels, quads;
static BOOL hasExplorer, hasSearchLabel, renderingThumbnail;
static double pageDownWidth;
extern void test_file_find(uint64_t app);
extern void test_find_events(uint64_t app, uint64_t first);
extern void record_find_clear(double x, double y);
extern void test_window_events(uint64_t app);
extern void test_window_organizations(uint64_t app, uint64_t collection);

static size_t symbols;
void hg_os_symbol(uint64_t canvas, double x, double y, double side, uint64_t rgb, double opacity, bool floating,
                  const uint8_t *name, size_t count) {
    assert(opacity > 0 && opacity <= 1);
    (void)floating;
    assert(canvas == 1 && isfinite(x+y+side) && side > 0 && rgb <= 0xffffff && name && count);
    if (count == strlen("xmark.circle.fill") && !memcmp(name, "xmark.circle.fill", count)) {
        record_find_clear(x + side / 2, y + side / 2);
    }
    symbols++;
}
void hg_os_begin(uint64_t canvas, double width, double height, const uint8_t *family, size_t length) {
    assert(!length || family);
    assert(canvas == 1);
    if (renderingThumbnail) assert(width == 272 && height >= 152 && height <= 224);
    else assert(width >= 780 && height >= 480);
    labels = quads = symbols = 0;
    hasExplorer = hasSearchLabel = NO;
    pageDownWidth = 0;
    record_find_clear(0, 0);
}
void hg_os_clip(uint64_t canvas, double x, double y, double w, double h) {
    assert(canvas == 1 && isfinite(x + y + w + h) && w > 0 && h > 0);
}
void hg_os_quad(uint64_t canvas, const QuadInst *instances, size_t count, bool floating) {
    (void)floating;
    assert(canvas == 1 && instances && count == 1);
    QuadInst q = instances[0];
    assert(isfinite(q.rect.x + q.rect.y + q.rect.z + q.rect.w) && q.rect.z > 0 && q.rect.w > 0);
    assert(q.fill.w >= 0 && q.fill.w <= 1 && q.second_ink.w >= 0 && q.second_ink.w <= 1);
    assert(q.shadow.w >= 0 && q.shadow.w <= 1);
    quads++;
}
void hg_os_fill(uint64_t canvas, double x, double y, double w, double h,
                double radius, uint64_t rgb, double opacity, bool body, bool floating) {
    assert(opacity > 0 && opacity <= 1);
    (void)floating;
    assert(canvas == 1 && isfinite(x + y + w + h) && radius >= 0 && rgb <= 0xffffff);
    (void)body;
    quads++;
}
extern double hg_os_caption_width(const uint8_t *, size_t, double, uint64_t);
double hg_os_label_width(uint64_t canvas, double size, uint64_t face, const uint8_t *bytes, size_t count) {
    assert(canvas == 1 && bytes && count && size > 0 && face < 16);
    return hg_os_caption_width(bytes, count, size, face);
}
void hg_os_text(uint64_t canvas, double x, double y, double w, double size, uint64_t rgb,
                double opacity, bool body, bool center, uint64_t face, bool floating, const uint8_t *data, size_t count) {
    (void)floating;
    assert(canvas == 1 && isfinite(x + y + w + size) && rgb <= 0xffffff && face < 18 && opacity >= 0 && opacity <= 1);
    (void)body;
    (void)center;
    NSString *label = [[NSString alloc] initWithBytes:data length:count encoding:NSUTF8StringEncoding];
    assert(label);
    if ([label isEqualToString:@"공간"]) hasExplorer = YES;
    if ([label isEqualToString:@"모든 공간 검색"]) hasSearchLabel = YES;
    if (face == 14 && [label isEqualToString:@"PageDown"]) pageDownWidth = w;
    labels++;
}
void hg_os_image(uint64_t canvas, uint64_t document, uint64_t key, double x, double y, double w, double h, double opacity, bool floating) {
    assert(canvas == 1 && document && key && !floating && isfinite(x + y + w + h) && w > 0 && h > 0);
    assert(opacity > 0 && opacity <= 1);
    record_picture(x, y, w, h);
}
bool hg_os_present(uint64_t canvas) { return canvas == 1 && labels && quads; }

static NSString *readKey(HGTextKey key) {
    uint8_t scratch[128];
    uint64_t len = hg_text(app,key,scratch,sizeof(scratch));
    assert(len < (1 << 22));
    NSMutableData *data = [NSMutableData dataWithLength:len + 1];
    assert(hg_text(app,key,data.mutableBytes,data.length) == len);
    return [[NSString alloc] initWithBytes:data.bytes length:len encoding:NSUTF8StringEncoding];
}

static void verify(bool ok, int line) {
    if (!ok || blood_last_trap_code()) {
        fprintf(stderr, "WorkspaceDriver.m:%d trap %d %s\n",line,blood_last_trap_code(),blood_last_trap_msg());
        NSLog(@"%@",readKey(HGTextMessage));
        abort();
    }
}
#define CHECK(expr) verify((expr), __LINE__)
#define SEND(op,a,b,str) CHECK(hg_action(app,op,a,b,UINT64_MAX,0,0,0,(const uint8_t *)(str),strlen(str)))
#define KEY(op,a) SEND(op,a,0,"")
#define INPUT(text) SEND(HGInsert,0,0,text)
#define GET(id) hg_query(app,id)

static void editing(void) {
    CHECK(GET(HGReady) == 1 && GET(HGDocument) != 0);
    CHECK(hg_render(app,1) && labels >= 3 && symbols >= 17 && hasExplorer && !hasSearchLabel);
    SEND(HGMark,1,0,"ㅎ");
    SEND(HGMark,1,0,"한");
    CHECK(GET(HGMarkedStart) == 0 && GET(HGMarkedLength) == 1);
    double rect[6];
    CHECK(hg_rect(app,1,0,rect,6));
    CHECK(hg_hit(app,rect[0],rect[1]+10) == 1);
    INPUT("한글");
    CHECK(!hg_motion_clock(app, 1000, true));
    CHECK(GET(HGMotionEnabled) && !GET(HGMotionActive));
    KEY(HGNewline,HGNoArgument);
    CHECK(GET(HGMotionActive) && hg_motion_clock(app, 1070, true) && hg_render(app, 1));
    double moving[6], settled[6];
    CHECK(hg_rect(app, GET(HGSelectionStart), 0, moving, 6));
    CHECK(!hg_motion_clock(app, 1155, true) && !GET(HGMotionActive));
    CHECK(hg_rect(app, GET(HGSelectionStart), 0, settled, 6) && !memcmp(moving, settled, sizeof(moving)));
    INPUT("두 번째");
    CHECK(GET(HGMotionActive) && hg_motion_clock(app, 1200, true));
    CHECK(!hg_motion_clock(app, 1201, false) && !GET(HGMotionActive));
    KEY(HGSetStyle,HGStyleTodo);
    KEY(HGToggleTask,HGNoArgument);
    SEND(HGSelect,0,2,"");
    test_selection_toolbar(app);
    CHECK(GET(HGDirty));
    KEY(HGSave,HGNoArgument);
    CHECK(!GET(HGDirty));
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번째"]);
    CHECK([readKey(HGTextDocumentData) containsString:@"formatting"]);
    KEY(HGToggleCompleted,HGNoArgument);
    CHECK(GET(HGCompletedHidden) && [readKey(HGTextBody) isEqualToString:@"한글"]);
    KEY(HGToggleCompleted,HGNoArgument);
    CHECK(!GET(HGCompletedHidden) && !GET(HGDirty) && [readKey(HGTextBody) isEqualToString:@"한글\n두 번째"]);
    SEND(HGSelect,0,0,"");
    SEND(HGKeyStroke,HGKeyCommand | HGKeyShift,0,"l");
    CHECK(GET(HGSelectionStart) == 0 && GET(HGSelectionLength) == 3);
    KEY(HGOutlineMode,HGNoArgument);
    CHECK(GET(HGBranchMode));
    KEY(HGOutlineMode,HGNoArgument);
    CHECK(!GET(HGBranchMode));
    KEY(HGToggleBranchPin,HGNoArgument);
    CHECK(hg_render(app,1));
    KEY(HGToggleBranchPin,HGNoArgument);
    KEY(HGRevealDocument,HGNoArgument);
    KEY(HGUndo,HGNoArgument);
    KEY(HGRedo,HGNoArgument);
    KEY(HGSave,HGNoArgument);
}

static void workspace(uint64_t collection) {
    uint64_t first = GET(HGDocument);
    KEY(HGNewDocument,collection);
    CHECK(GET(HGField) == HGNewDocument);
    SEND(HGMark,1,0,"회");
    INPUT("회의 기록");
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGField) && GET(HGDocument) != first && [readKey(HGTextDocumentName) isEqualToString:@"회의 기록"]);
    INPUT("본");
    KEY(HGAutosave,HGSaveBackground); // Timer submission must not release the dirty edit before acknowledgement.
    CHECK(GET(HGDirty));
    INPUT("문");
    KEY(HGAutosave,HGSaveSynchronous); // Window close joins the first commit and saves the later edit.
    CHECK(!GET(HGDirty) && test_saved_autosave(GET(HGDocument)));
    KEY(HGSplitPane,HGPaneRight);
    CHECK(hg_render(app,1));
    KEY(HGOpenDocument,first);
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번째"]);
    test_find_events(app, first);
    KEY(HGRename,HGNoArgument);
    SEND(HGMark,1,0,"회");
    KEY(HGNewline,HGNoArgument);
    CHECK(GET(HGField) == HGRename && !GET(HGMarkedLength) && hg_render(app,1));
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGField) && [readKey(HGTextDocumentName) isEqualToString:@"회의 기록"]);
    KEY(HGRename,HGNoArgument);
    INPUT("주간 회의");
    KEY(HGNewline,HGNoArgument);
    CHECK([readKey(HGTextDocumentName) isEqualToString:@"주간 회의"]);
    KEY(HGNewDocument,HGNoArgument);
    INPUT("취소 제목");
    KEY(HGCancel,HGNoArgument);
    CHECK([readKey(HGTextDocumentName) isEqualToString:@"주간 회의"]);
    KEY(HGSetting,HGSettingNightWriting);
    CHECK(GET(HGNight));
    CHECK(GET(HGWritingMode) && GET(HGThemeChanged));
    KEY(HGSetting,HGSettingSystem);
    CHECK(hg_environment(app,0,1,0x0a84ff) && GET(HGNight) && !GET(HGThemeChanged));
    NSString *suite = NSUUID.UUID.UUIDString;
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [defaults setObject:@"unknown" forKey:uiStyleKey];
    CHECK(!syncUIStyle(app, defaults, NO) && GET(HGUIStyle) == HGSettingDeskStyle);
    CHECK(!hg_apply_ui_style(app,HGSettingLight));
    KEY(HGSetting,HGSettingMacOSStyle);
    CHECK(GET(HGUIStyleChanged) && !GET(HGThemeChanged));
    CHECK(hg_environment(app,0,1,0x0a84ff) && GET(HGUIStyleChanged));
    CHECK(!syncUIStyle(app, defaults, YES) && [[defaults stringForKey:uiStyleKey] isEqual:@"unknown"]);
    CHECK(syncUIStyle(app, defaults, NO) && [[defaults stringForKey:uiStyleKey] isEqual:@"macOS"]);
    CHECK(!GET(HGUIStyleChanged) && GET(HGUIStyle) == HGSettingMacOSStyle);
    KEY(HGSetting,HGSettingMacOSStyle);
    CHECK(!GET(HGUIStyleChanged));
    [defaults setObject:@"figma" forKey:uiStyleKey];
    CHECK(!syncUIStyle(app, defaults, YES) && GET(HGUIStyle) == HGSettingFigmaStyle);
    CHECK(!GET(HGUIStyleChanged) && [[defaults stringForKey:uiStyleKey] isEqual:@"figma"]);
    CHECK(hg_apply_ui_style(app, HGSettingDeskStyle));
    CHECK(!syncUIStyle(app, defaults, NO) && GET(HGUIStyle) == HGSettingFigmaStyle);
    [defaults removePersistentDomainForName:suite];
    CHECK(!syncUIStyle(app, defaults, NO) && GET(HGUIStyle) == HGSettingDeskStyle);
    KEY(HGSetting,HGSettingLight);
    CHECK(!GET(HGNight) && GET(HGThemeMode) == 1);
    CHECK(!hg_environment(app,3,0,0));
    KEY(HGSetting,HGSettingNightWriting);
    CHECK(GET(HGNight) && GET(HGWritingMode) && GET(HGThemeMode) == 1);
    KEY(HGSetting,HGSettingSmaller);
    KEY(HGSidebar,HGToolSettings);
    CHECK(hg_render(app,1));
    // Arrow from night writing to Figma UI3. Activation keeps the radio focused.
    for (int row = 0; row < 7; ++row) KEY(HGControlKey,HGControlNext);
    KEY(HGControlKey,HGControlActivate);
    CHECK(GET(HGUIStyle) == HGSettingFigmaStyle && GET(HGControlsActive) && GET(HGWritingMode));
    KEY(HGControlKey,HGControlPrevious);
    KEY(HGControlKey,HGControlActivate);
    CHECK(GET(HGUIStyle) == HGSettingMacOSStyle && GET(HGThemeMode) == 1);
    for (NSNumber *style in @[@(HGSettingDeskStyle), @(HGSettingFigmaStyle), @(HGSettingMacOSStyle)]) {
        clickPart(app, HGSetting, style.integerValue);
        CHECK(hg_render(app,1) && GET(HGUIStyle) == style.unsignedLongLongValue);
        CHECK(GET(HGUIStyleChanged) && GET(HGWritingMode) && GET(HGThemeMode) == 1);
        CHECK(syncUIStyle(app, defaults, NO) && !GET(HGUIStyleChanged));
    }
    [defaults removePersistentDomainForName:suite];
    CHECK(!syncUIStyle(app, defaults, NO) && GET(HGUIStyle) == HGSettingDeskStyle);
    KEY(HGShortcuts,HGNoArgument);
    CHECK(hg_render(app,1));
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    KEY(HGSidebar,HGToolSpaces);
    KEY(HGPalette,HGNoArgument);
    INPUT("새 컬렉션");
    KEY(HGNewline,HGNoArgument);
    CHECK(GET(HGField) == HGNewCollection);
    INPUT("초안 자료");
    KEY(HGNewline,HGNoArgument);
    KEY(HGSave,HGNoArgument);
    CHECK(!GET(HGDirty));
}

static void linkedDocuments(uint64_t collection) {
    KEY(HGNewDocument,collection);
    INPUT("원본");
    KEY(HGNewline,HGNoArgument);
    uint64_t source = GET(HGDocument);
    INPUT("/page");
    KEY(HGNewline,HGNoArgument);
    CHECK(GET(HGField) == HGNewPage);
    INPUT("새로 연결한 문서");
    KEY(HGNewline,HGNoArgument);
    uint64_t linked = GET(HGDocument);
    CHECK(linked != source && [readKey(HGTextDocumentName) isEqualToString:@"새로 연결한 문서"]);
    KEY(HGOpenDocument,source);
    CHECK(GET(HGLength) == 1);
    KEY(HGSelectAll,HGNoArgument);
    CHECK([readKey(HGTextSelection) containsString:@"새로 연결한 문서"]);
    CHECK(hg_render(app,1));
    KEY(HGMove,HGMoveDocumentEnd);
    KEY(HGNewline,HGNoArgument);
    INPUT("전달할 행");
    // The chooser temporarily borrows the main column and returns to the dock.
    KEY(HGSidebar,HGToolDiscussion);
    KEY(HGSetting,HGSettingSidebarSide);
    KEY(HGShortcuts,HGNoArgument);
    KEY(HGCopyBranch,HGNoArgument);
    KEY(HGSidebar,HGNoArgument);
    CHECK(!(GET(HGMainMenuState) & HGDiscussionVisible));
    KEY(HGCopyBranch,HGNoArgument);
    CHECK(hg_render(app,1) && GET(HGDocument) == source);
    SEND(HGCopyBranch,linked,source,"");
    CHECK(!(GET(HGMainMenuState) & HGDiscussionVisible));
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    CHECK(!(GET(HGMainMenuState) & HGDiscussionVisible));
    KEY(HGSetting,HGSettingSidebarSide);
    KEY(HGSidebar,HGToolSpaces);
    CHECK([readKey(HGTextBody) containsString:@"전달할 행"]);
    KEY(HGOpenDocument,source);
    KEY(HGMove,HGMoveDocumentEnd);
    KEY(HGMoveBranch,linked);
    CHECK(GET(HGDocument) == linked);
    KEY(HGOpenDocument,source);
    CHECK(![readKey(HGTextBody) containsString:@"전달할 행"]);
    KEY(HGSidebar,HGToolDiscussion);
    CHECK(hg_render(app,1));
    // Opening Shortcuts in the palette selects a dock tool. Closing it restores the other stack.
    KEY(HGSetting,HGSettingSidebarSide);
    CHECK(GET(HGMainMenuState) & HGDiscussionVisible);
    KEY(HGPalette,HGNoArgument);
    INPUT("키보드 단축키 보기");
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGField) && !(GET(HGMainMenuState) & HGDiscussionVisible));
    KEY(HGPalette,HGNoArgument);
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGField) && !(GET(HGMainMenuState) & HGDiscussionVisible));
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    CHECK(!(GET(HGMainMenuState) & HGDiscussionVisible));
    KEY(HGShortcuts,HGNoArgument);
    KEY(HGToggleNavigation,HGNoArgument);
    CHECK(!(GET(HGMainMenuState) & (HGSidebarVisible | HGDiscussionVisible)));
    KEY(HGToggleNavigation,HGNoArgument);
    KEY(HGSetting,HGSettingSidebarSide);
    SEND(HGSidebar,HGToolSpaces,HGPanelShow,"");
    KEY(HGSidebar,HGToolDiscussion);
    KEY(HGAddComment,HGNoArgument);
    INPUT("댓글 테스트");
    KEY(HGShortcuts,HGNoArgument);
    CHECK(GET(HGField) == HGAddComment && [readKey(HGTextBody) isEqualToString:@"댓글 테스트"]);
    CHECK(!hg_action(app,HGFilterShortcuts,0,0,0,0,0,0,NULL,0));
    SEND(HGShortcutOptions,0,HGShortcutUser,"");
    SEND(HGShortcutOptions,0,HGShortcutAll,"");
    CHECK(GET(HGField) == HGAddComment && [readKey(HGTextBody) isEqualToString:@"댓글 테스트"]);
    CHECK(!hg_action(app,HGShortcutOptions,0,HGShortcutRecordSearch,0,0,0,0,NULL,0));
    CHECK(!hg_action(app,HGChangeShortcut,0,0,0,0,0,0,NULL,0));
    CHECK(!hg_action(app,HGToggleNavigation,0,0,0,0,0,0,NULL,0));
    test_shortcut_prompt_dock(app);
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    CHECK(GET(HGField) == HGAddComment && [readKey(HGTextBody) isEqualToString:@"댓글 테스트"]);
    KEY(HGNewline,HGNoArgument);
    CHECK(GET(HGField) == HGIdle);
    CHECK(hg_render(app,1));
    KEY(HGSidebar,HGToolSpaces);
}

static void standalone(void) {
    uint64_t workspace = app;
    NSString *body = readKey(HGTextBody);
    NSData *data = [readKey(HGTextDocumentData) dataUsingEncoding:NSUTF8StringEncoding];
    CHECK(test_open_outline(500,data.bytes,data.length));
    app = hg_file_open(500, (const uint8_t *)"test.r6", 7, data.bytes, data.length);
    CHECK(app && GET(HGIsFileWindow) && [readKey(HGTextBody) isEqualToString:body]);
    CHECK(hg_render(app,1) && !hasExplorer);
    test_file_find(app);
    SEND(HGMark,1,0,"ㄱ");
    CHECK(GET(HGMarkedLength) == 1 && !hg_file_close(app));
    INPUT("가");
    CHECK(GET(HGDirty) && !hg_file_close(app));
    CHECK(!hg_action(app,HGNewDocument,0,0,0,0,0,0,(const uint8_t *)"",0));
    KEY(HGUndo,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:body]);
    CHECK(hg_query(workspace, HGMarkedStart) == UINT64_MAX);
    CHECK(!hg_file_close(workspace));
    KEY(HGReloadFile,HGNoArgument);
    INPUT("다시 읽기");
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGDirty) && hg_file_close(app));
    dp_close_file(500);
    app = workspace;
    CHECK(!GET(HGIsFileWindow) && !GET(HGDirty) && [readKey(HGTextBody) isEqualToString:body]);
    uint64_t clean = hg_file_open(501, (const uint8_t *)"copy.r6",7,data.bytes,data.length);
    CHECK(clean && hg_file_close(clean));
}

static void persistence(uint64_t collection) {
    KEY(HGExportOutline,HGNoArgument);
    CHECK(GET(HGEffect) == HGEffectExport && [readKey(HGTextEffectPayload) containsString:@"새로 연결한 문서"]);
    KEY(HGClearEffect,HGNoArgument);
    uint64_t before = GET(HGTabCount);
    SEND(HGNewDocument,collection,HGCreateNumbered,"");
    CHECK(GET(HGTabCount) == before + 1 && !GET(HGField) && [readKey(HGTextDocumentName) hasPrefix:@"제목 없음 "]);
    uint64_t numbered = GET(HGDocument);
    NSString *title = readKey(HGTextDocumentName);
    INPUT("보존할 내용");
    KEY(HGCloseTab,HGNoArgument);
    CHECK(GET(HGTabCount) == before);
    KEY(HGOpenDocument,numbered);
    CHECK(GET(HGDocument) == numbered && [readKey(HGTextBody) isEqualToString:@"보존할 내용"]);
    KEY(HGCloseTab,HGNoArgument);
    SEND(HGNewDocument,collection,HGCreateNumbered,"");
    CHECK(GET(HGDocument) != numbered && ![readKey(HGTextDocumentName) isEqualToString:title]);
    INPUT("저장한 내용");
    KEY(HGSave,HGNoArgument);
    INPUT("추가 입력");
    KEY(HGReloadFile,HGNoArgument);
    INPUT("다시 읽기");
    KEY(HGNewline,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"저장한 내용"]);
    // Opening and closing the panel rewraps the body. Keep its active end in view.
    NSString *longLine = [@"" stringByPaddingToLength:3200 withString:@"줄바꿈 확인 " startingAtIndex:0];
    INPUT(longLine.UTF8String);
    uint64_t caret = GET(HGSelectionStart);
    double pos[6];
    CHECK(hg_rect(app,caret,0,pos,6) && hg_hit(app,pos[0],pos[1]+5) == caret);
    SEND(HGKeyStroke,HGKeyCommand,0,"/");
    CHECK(hg_rect(app,caret,0,pos,6) && hg_hit(app,pos[0],pos[1]+5) == caret);
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    CHECK(hg_rect(app,caret,0,pos,6) && hg_hit(app,pos[0],pos[1]+5) == caret);
    KEY(HGUndo,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"저장한 내용"]);
    SEND(HGKeyStroke,HGKeyCommand,0,"/");
    HGShortcutPress held = {0};
    // A space-only query must not move the next keystroke behind collapsed groups.
    SEND(HGShortcutOptions,0,HGAllShortcutGroups,"");
    KEY(HGFilterShortcuts,HGNoArgument);
    INPUT(" ");
    KEY(HGVisualMove,HGVisualDown);
    KEY(HGTab,HGNoArgument);
    CHECK(GET(HGField) == HGFilterShortcuts && [readKey(HGTextBody) isEqualToString:@" "]);
    KEY(HGCancel,HGNoArgument);
    SEND(HGShortcutOptions,0,HGAllShortcutGroups,"");
    KEY(HGFilterShortcuts,HGNoArgument);
    CHECK(!shortcutRepeat(&held,kVK_LeftArrow,false,app));
    CHECK(!shortcutRepeat(&held,kVK_LeftArrow,true,app));
    CHECK(!shortcutRepeat(&held,kVK_ANSI_KeypadEnter,false,app));
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGShortcutFocus) && shortcutRepeat(&held,kVK_ANSI_KeypadEnter,true,app));
    SEND(HGChangeShortcut,0,0,"");
    CHECK(!shortcutRepeat(&held,kVK_Tab,false,app));
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\t");
    CHECK(!GET(HGShortcutFocus) && shortcutRepeat(&held,kVK_Tab,true,app));
    SEND(HGChangeShortcut,0,0,"");
    CHECK(!shortcutRepeat(&held,kVK_Delete,false,app));
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\x7f");
    KEY(HGCancelShortcut,HGNoArgument);
    CHECK(shortcutRepeat(&held,kVK_Delete,true,app));
    CHECK(!shortcutRepeat(&held,kVK_Delete,false,app));
    CHECK(!shortcutRepeat(&held,kVK_Delete,true,app));
    // A captured key is only a proposal until Return.
    SEND(HGChangeShortcut,0,0,"");
    CHECK(!hg_action(app,HGPasteRich,0,0,0,0,0,0,NULL,0));
    CHECK(!hg_action(app,HGPasteImage,0,0,0,0,0,0,NULL,0));
    CHECK(GET(HGShortcutFocus) && [readKey(HGTextBody) isEqualToString:@"저장한 내용"]);
    SEND(HGKeyStroke,HGKeyControl,0,"\uf72d");
    CHECK(hg_render(app,1) && pageDownWidth > 18);
    SEND(HGKeyStroke,HGKeyCommand,0,"n");
    CHECK(GET(HGRecordingShortcut) && !GET(HGField));
    CHECK(!shortcutRepeat(&held,kVK_Return,false,app));
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\r");
    CHECK(!GET(HGRecordingShortcut) && !GET(HGField));
    CHECK(shortcutRepeat(&held,kVK_Return,true,app));
    CHECK(!shortcutRepeat(&held,kVK_Return,false,app));
    CHECK(!shortcutRepeat(&held,kVK_Return,true,app));
    SEND(HGChangeShortcut,0,0,"");
    SEND(HGKeyStroke,HGKeyCommand,0,"j");
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\x1b");
    CHECK(!GET(HGRecordingShortcut) && !GET(HGField) && !hg_shortcut_table(app));
    SEND(HGChangeShortcut,0,0,"");
    SEND(HGKeyStroke,HGKeyCommand,0,"c");
    KEY(HGFocus,NO);
    CHECK(hg_render(app,1));
    KEY(HGFocus,YES);
    CHECK(!GET(HGRecordingShortcut) && !GET(HGField));
    // Resume the same draft. Its conflict still prevents saving.
    SEND(HGChangeShortcut,0,0,"");
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\r");
    CHECK(GET(HGRecordingShortcut) && !GET(HGField));
    // Shift-Tab stays in the recorder. Replace the candidate and save with Return.
    SEND(HGKeyStroke,HGKeyShift,0,"\t");
    CHECK(GET(HGRecordingShortcut) && !GET(HGField));
    SEND(HGKeyStroke,HGKeyCommand,0,"j");
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\r");
    CHECK(!GET(HGRecordingShortcut) && !GET(HGField));
    // Use the new binding immediately, with the panel still on screen.
    SEND(HGKeyStroke,HGKeyCommand,0,"j");
    CHECK(GET(HGField) == HGNewDocument && !GET(HGAwaitingChord) && !GET(HGRecordingShortcut));
    KEY(HGCancel,HGNoArgument);
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    KEY(HGSetting,HGSettingReplacements);
    KEY(HGSetting,HGSettingAddReplacement);
    INPUT("~>");
    KEY(HGNewline,HGNoArgument);
    CHECK(GET(HGField) == HGEditReplacement && GET(HGLength) == 0);
    INPUT("⇒");
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGField));
    KEY(HGSetting,HGSettingSaveReplacements);
    KEY(HGSaveAs,HGNoArgument);
    CHECK(GET(HGField) == HGSaveAs);
    INPUT("검증 사본");
    KEY(HGNewline,HGNoArgument);
    CHECK([readKey(HGTextDocumentName) isEqualToString:@"검증 사본"]);
    uint64_t doc = GET(HGDocument);
    KEY(HGStart,HGNoArgument);
    CHECK(GET(HGDocument) == doc && GET(HGNight));
    SEND(HGKeyStroke,HGKeyCommand,0,"j");
    CHECK(GET(HGField) == HGNewDocument && !GET(HGAwaitingChord));
    KEY(HGCancel,HGNoArgument);
    CHECK(hg_render(app,1));
}

static void savedShortcutChord(void) {
    static const uint8_t archive[] = "[{\"command\":\"file.newDocumentHere\",\"key\":\"cmd+y a\"}]";
    uint64_t length = dp_shortcut_read(NULL, 0);
    CHECK(length && length < 4096);
    NSMutableData *previous = [NSMutableData dataWithLength:length];
    CHECK(dp_shortcut_read(previous.mutableBytes, previous.length) == length);
    uint64_t revision = dp_shortcut_save(dp_shortcut_revision(), archive, sizeof(archive) - 1);
    CHECK(revision);

    uint64_t doc = GET(HGDocument);
    KEY(HGStart,HGNoArgument);
    CHECK(doc && GET(HGDocument) == doc && !GET(HGField));
    SEND(HGKeyStroke,HGKeyCommand,0,"y");
    CHECK(GET(HGAwaitingChord) && GET(HGRecordingShortcut) && !GET(HGField));
    SEND(HGKeyStroke,HGKeyUnmodified,0,"\x1b");
    CHECK(!GET(HGAwaitingChord) && !GET(HGRecordingShortcut) && !GET(HGField));
    SEND(HGKeyStroke,HGKeyCommand,0,"y");
    CHECK(GET(HGAwaitingChord) && !GET(HGField));
    KEY(HGExpireChord,HGNoArgument);
    CHECK(!GET(HGAwaitingChord) && !GET(HGRecordingShortcut) && !GET(HGField));
    SEND(HGKeyStroke,HGKeyCommand,0,"y");
    CHECK(GET(HGAwaitingChord) && !GET(HGField));
    SEND(HGKeyStroke,HGKeyUnmodified,0,"a");
    CHECK(GET(HGField) == HGNewDocument && !GET(HGAwaitingChord) && !GET(HGRecordingShortcut));
    KEY(HGCancel,HGNoArgument);

    CHECK(dp_shortcut_save(revision, previous.bytes, previous.length));
    KEY(HGFocus,YES);
}

static void windows(void) {
    uint64_t tab = GET(HGCurrentTab);
    uint64_t count = GET(HGTabCount);
    double bounds[8];
    CHECK(hg_tab_bounds(app, tab, bounds, 8));
    CHECK(hg_tab_strip(app, bounds[2], bounds[3]));
    CHECK(!hg_tab_strip(app, 450, 200));
    CHECK(hg_action(app,HGMouseDown,1,0,0,0,bounds[2],bounds[3],NULL,0));
    CHECK(GET(HGDraggedTab) == tab && hg_tab_hover(app, tab, 450, 200));
    KEY(HGCancel,HGNoArgument);
    CHECK(GET(HGDraggedTab) == 0 && GET(HGCurrentTab) == tab && GET(HGTabCount) == count);
    renderingThumbnail = YES;
    CHECK(hg_tab_render(app, tab, 1) && labels >= 2 && quads >= 3);
    renderingThumbnail = NO;
    test_window_events(app);
}

static void overlayOrder(void) {
    HGOverlay overlay = {0};
    assert(HGOverlayFlags(&overlay, HGQuad) == UI_FLAG_OVERLAY);
    assert(ui_draw_band(HGOverlayFlags(&overlay, HGImage)) == 0);
    assert(ui_draw_band(HGOverlayFlags(&overlay, HGText)) == 0);
    assert(ui_draw_band(HGOverlayFlags(&overlay, HGQuad)) == 1);
    assert(ui_draw_band(HGOverlayFlags(&overlay, HGText)) == 1);
    assert(ui_draw_band(HGOverlayFlags(&overlay, HGImage)) == 2);
    assert(ui_draw_band(HGOverlayFlags(&overlay, HGQuad)) == 3);
}

uint64_t hg_os_run(uint64_t h, double w, double height, double minW, double minH) {
    assert(h && w >= minW && height >= minH);
    app = h;
    overlayOrder();
    CHECK(test_init() == 1);
    KEY(HGStart,HGNoArgument);
    KEY(HGFocus,YES);
    uint64_t collection = test_control_events(app);
    editing();
    standalone();
    workspace(collection);
    linkedDocuments(collection);
    persistence(collection);
    savedShortcutChord();
    windows();
    // A search in the opposite stack is passive while Shortcuts has focus.
    KEY(HGSetting,HGSettingSidebarSide);
    KEY(HGSearch,HGNoArgument);
    KEY(HGShortcuts,HGNoArgument);
    CHECK(!GET(HGField));
    KEY(HGCancel,HGNoArgument);
    CHECK(GET(HGBranchMode));
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGBranchMode));
    SEND(HGSidebar,HGToolShortcuts,HGPanelHide,"");
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGBranchMode));
    KEY(HGSetting,HGSettingSidebarSide);
    KEY(HGCancel,HGNoArgument);
    CHECK(GET(HGBranchMode) && hg_render(app,1));
    NSString *before = readKey(HGTextBody);
    INPUT("모드에서 무시할 입력");
    CHECK([readKey(HGTextBody) isEqualToString:before]);
    KEY(HGSelectAll,HGNoArgument);
    NSString *selected = readKey(HGTextRichSelection);
    CHECK(selected.length > 0);
    KEY(HGEditRow,HGRowDuplicate);
    CHECK(![readKey(HGTextBody) isEqualToString:before]);
    KEY(HGUndo,HGNoArgument);
    // BikeChecks: Undo after duplicating rows restores the original outline selection.
    CHECK(GET(HGBranchMode) && [readKey(HGTextBody) isEqualToString:before] && [readKey(HGTextRichSelection) isEqualToString:selected]);
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGBranchMode));
    test_document_events(app, collection);
    test_window_organizations(app, collection);
    KEY(HGStop,HGNoArgument);
    return 73;
}

int main(void) {
    @autoreleasepool {
        assert(blood_thread_enter() == 0);
        // The Blood service suite runs before this driver in core.sh.
        uint64_t code = hg_main();
        if (blood_last_trap_code()) fprintf(stderr,"%s\n",blood_last_trap_msg());
        assert(!blood_last_trap_code() && code == 73);
        blood_thread_leave();
        test_cleanup();
        puts("Blood UI · 한글 · 실제 SQLite · 서식 · 탭과 분할 · 찾기 · 명령 팔레트 · 창별 조직 통합 통과");
    }
}
