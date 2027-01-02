#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import <assert.h>

extern bool test_workspace_account(uint64_t count);

static NSArray *parts(uint64_t app) {
    uint8_t header[1];
    uint64_t length = hg_text(app,HGTextControls,header,1);
    assert(length > 2 && length < 1024 * 1024);
    NSMutableData *data = [NSMutableData dataWithLength:length];
    assert(hg_text(app,HGTextControls,data.mutableBytes,length) == length);
    NSArray *list = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert([list isKindOfClass:NSArray.class] && list.count);
    return list;
}

static NSDictionary *focused(uint64_t app) {
    NSDictionary *result = nil;
    for (NSDictionary *item in parts(app)) {
        assert([item[@"label"] length] && [item[@"w"] doubleValue] > 0 && [item[@"h"] doubleValue] > 0);
        if (![item[@"focused"] boolValue]) continue;
        assert(result == nil && [item[@"enabled"] boolValue]);
        result = item;
    }
    return result;
}

static BOOL command(uint64_t app, HGControlNavigation key) {
    return hg_action(app,HGControlKey,key,0,0,0,0,0,NULL,0);
}

static NSDictionary *findPart(uint64_t handle, HGAction op, NSInteger arg) {
    for (NSDictionary *item in parts(handle)) {
        if ([item[@"op"] unsignedLongLongValue] == op && (arg < 0 || [item[@"a"] integerValue] == arg)) return item;
    }
    return nil;
}

static void clickControl(uint64_t handle, NSDictionary *p) {
    assert(p && [p[@"enabled"] boolValue]);
    double x = [p[@"x"] doubleValue] + [p[@"w"] doubleValue] * 0.5;
    double y = [p[@"y"] doubleValue] + [p[@"h"] doubleValue] * 0.5;
    assert(hg_action(handle,HGMouseDown,1,0,0,0,x,y,NULL,0));
    assert(hg_action(handle,HGMouseUp,0,0,0,0,x,y,NULL,0));
}

void clickPart(uint64_t handle, HGAction op, NSInteger arg) {
    NSDictionary *p = findPart(handle,op,arg);
    if (!p || ![p[@"enabled"] boolValue]) fprintf(stderr, "클릭 실패 op=%ld arg=%ld\n", (long)op, (long)arg);
    clickControl(handle,p);
}

void clickMenuItem(uint64_t app, NSString *label) {
    assert(!hg_query(app,HGEffect) && hg_pane_menu_state(app));
    for (NSDictionary *item in parts(app)) {
        if ([item[@"op"] unsignedLongLongValue] == HGPaneItem && [item[@"label"] isEqualToString:label]) {
            clickControl(app,item);
            assert(!hg_pane_menu_state(app));
            return;
        }
    }
    fprintf(stderr, "메뉴 항목을 찾지 못했습니다. %s\n", label.UTF8String);
    assert(false);
}

static void workspacePopoverChecks(uint64_t app) {
    uint64_t document = hg_query(app,HGDocument), tab = hg_query(app,HGCurrentTab);
    uint64_t start = hg_query(app,HGSelectionStart), length = hg_query(app,HGSelectionLength);
    assert(document && tab && !findPart(app,HGNewWorkspace,0));
    // The personal owner is the default. Another administrator target enables the picker.
    for (uint64_t count = 1; count <= 2; ++count) {
        assert(test_workspace_account(count));
        assert(hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0));
        clickPart(app,HGNewWorkspace,0);
        assert(hg_query(app,HGField) == HGCreateWorkspace && hg_query(app,HGDocument) == document);
        NSDictionary *picker = findPart(app,HGWorkspaceOwner,-1);
        assert([picker[@"enabled"] boolValue] == (count == 2));
        assert([findPart(app,HGDismiss,0)[@"enabled"] boolValue]);
        NSDictionary *create = findPart(app,HGSubmit,0);
        assert(create && ![create[@"enabled"] boolValue]);
        const char *name = "세미나";
        assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
        assert(hg_action(app,HGShortcuts,0,0,0,0,0,0,NULL,0) && !hg_query(app,HGField));
        assert(hg_action(app,HGSidebar,HGToolShortcuts,HGPanelHide,0,0,0,0,NULL,0));
        clickPart(app,HGNewWorkspace,0);
        uint8_t resumed[32];
        assert(hg_text(app,HGTextBody,resumed,sizeof(resumed)) == strlen(name) && !memcmp(resumed,name,strlen(name)));
        create = findPart(app,HGSubmit,0);
        assert(create && [create[@"enabled"] boolValue]);
        assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
        assert(!hg_query(app,HGField) && hg_query(app,HGDocument) == document && hg_query(app,HGCurrentTab) == tab);
        assert(hg_query(app,HGSelectionStart) == start && hg_query(app,HGSelectionLength) == length);
    }
    assert(test_workspace_account(0));
    assert(hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,HGNewWorkspace,0));
}

static void galleryChecks(uint64_t app) {
    uint64_t doc = hg_query(app,HGDocument), mode = hg_query(app,HGThemeMode);
    assert(hg_action(app,HGGallery,0,0,0,0,0,0,NULL,0) && hg_query(app,HGEffect) == HGEffectGallery);
    assert(hg_action(app,HGClearEffect,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGPalette,0,0,0,0,0,0,NULL,0));
    NSData *query = [@"컴포넌트" dataUsingEncoding:NSUTF8StringEncoding];
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,query.bytes,query.length));
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0) && hg_query(app,HGEffect) == HGEffectGallery);
    assert(hg_action(app,HGClearEffect,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGIdle);
    uint64_t g = hg_gallery_open();
    assert(g && hg_query(g,HGGalleryActive) && !hg_gallery_close(app));
    assert(hg_action(g,HGResize,0,0,0,0,786,584,NULL,0));
    assert(hg_render(g,1) && hg_query(g,HGTabCount) == 2);
    for (NSDictionary *p in parts(g)) {
        assert([p[@"x"] doubleValue] >= 0 && [p[@"x"] doubleValue] + [p[@"w"] doubleValue] <= 787);
        assert([p[@"y"] doubleValue] >= 0 && [p[@"y"] doubleValue] + [p[@"h"] doubleValue] <= 584);
    }
    clickPart(g,HGSetting,HGSettingDark);
    assert(hg_query(g,HGThemeMode) == 2 && hg_query(g,HGNight));
    clickPart(g,HGSetting,HGSettingNightWriting);
    assert(hg_query(g,HGWritingMode));
    clickPart(g,HGSpaceGroup,0);
    assert(![findPart(g,HGSubmit,1)[@"enabled"] boolValue]);
    clickPart(g,HGToggleFavorite,1);
    assert([findPart(g,HGToggleFavorite,1)[@"selected"] boolValue]);
    clickPart(g,HGPreviewCollection,21);
    assert([findPart(g,HGPreviewCollection,21)[@"selected"] boolValue]);
    clickPart(g,HGDockTool,HGToolInbox);
    assert([findPart(g,HGDockTool,HGToolInbox)[@"label"] isEqualToString:@"인박스"]);
    clickPart(g,HGCloseTab,-1);
    assert(hg_query(g,HGTabCount) == 1);
    clickPart(g,HGNewTab,-1);
    assert(hg_query(g,HGTabCount) == 2);
    clickPart(g,HGSelectTab,-1);
    assert(hg_action(g,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"ㄴ",3));
    assert(!command(g,HGControlNextGroup));
    assert(hg_action(g,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)"노트",6));
    assert(findPart(g,HGOpenDocument,2) && !findPart(g,HGOpenDocument,1));
    clickPart(g,HGClearSearch,0);
    assert(findPart(g,HGOpenDocument,1));
    clickPart(g,HGSpaceHeader,1);
    assert(!hg_action(g,HGNewDocument,0,0,0,0,0,0,NULL,0));
    assert(command(g,HGControlNextGroup) && command(g,HGControlNextGroup) && command(g,HGControlNext) && command(g,HGControlActivate));
    assert(hg_query(g,HGThemeMode) == 1);
    clickPart(g,HGGallery,0);
    assert(!hg_query(g,HGWritingMode) && !hg_query(g,HGThemeMode) && hg_render(g,1));
    assert(hg_gallery_close(g) && !hg_gallery_close(g));
    assert(hg_query(app,HGDocument) == doc && hg_query(app,HGThemeMode) == mode && !hg_query(app,HGEffect));
}

static NSDictionary *shortcutAction(uint64_t app, HGShortcutOption code) {
    for (NSDictionary *p in parts(app)) {
        if ([p[@"op"] unsignedLongLongValue] == HGShortcutOptions && [p[@"b"] unsignedLongLongValue] == code) return p;
    }
    return nil;
}

static void dragDock(uint64_t app, double x, double y, double toX, double toY) {
    assert(hg_action(app,HGMouseDown,1,0,0,0,x,y,NULL,0));
    assert(hg_action(app,HGDrag,0,0,0,0,toX,toY,NULL,0));
    assert(hg_action(app,HGMouseUp,0,0,0,0,toX,toY,NULL,0));
}

static void shortcutDockChecks(uint64_t app) {
    // Drafts must cover Settings, and the later reorder check needs six icons on the main rail.
    assert(hg_action(app,HGExpandDock,HGToolSpaces,HGDockMain,0,0,0,0,NULL,0));
    for (NSNumber *tool in @[@(HGToolSearch), @(HGToolOrganization), @(HGToolInbox), @(HGToolSettings)])
        assert(hg_action(app,HGMoveDock,tool.unsignedLongLongValue,HGDockMain,0,0,0,0,NULL,0));
    NSDictionary *icon = findPart(app,HGDockTool,HGToolShortcuts);
    assert([icon[@"label"] isEqualToString:@"단축키"] && ![icon[@"selected"] boolValue]);
    double right = [icon[@"x"] doubleValue] + 15, bottom = [icon[@"y"] doubleValue] + 14;
    clickControl(app,icon);
    NSDictionary *search = findPart(app,HGFilterShortcuts,0);
    assert(search && [findPart(app,HGDockTool,HGToolShortcuts)[@"selected"] boolValue]);
    const double inset = 8, border = [search[@"x"] doubleValue] - inset;
    clickControl(app,search);
    // One point inside the document still belongs to the panel's resize grip.
    dragDock(app,border - 1,200,border - 32,200);
    assert([findPart(app,HGFilterShortcuts,0)[@"x"] doubleValue] < border && !hg_query(app,HGField));
    dragDock(app,border - 31,200,border,200);
    clickControl(app,icon);
    assert(!findPart(app,HGFilterShortcuts,0));

    // Both menu and drag must split the visible explorer before dismissing the draft.
    const char *draft = "새 폴더 초안";
    clickPart(app,HGDockTool,HGToolSettings);
    assert(hg_action(app,HGNewCollection,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)draft,strlen(draft)));
    assert(findPart(app,HGSidebar,HGToolSpaces) && hg_action(app,HGDockBelow,HGToolShortcuts,HGToolSpaces,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && findPart(app,HGSidebar,HGToolSpaces) && findPart(app,HGFilterShortcuts,0));
    assert(hg_action(app,HGExpandDock,HGToolShortcuts,HGDockOther,0,0,0,0,NULL,0));
    clickPart(app,HGSidebar,HGToolShortcuts);
    clickPart(app,HGDockTool,HGToolSettings);
    assert(hg_action(app,HGNewCollection,0,0,0,0,0,0,NULL,0));
    uint8_t restored[64];
    assert(hg_text(app,HGTextBody,restored,sizeof(restored)) == strlen(draft) && !memcmp(restored,draft,strlen(draft)));
    dragDock(app,right,bottom,30,bottom - 50);
    assert(!hg_query(app,HGField) && hg_action(app,HGNewCollection,0,0,0,0,0,0,NULL,0));
    assert(hg_text(app,HGTextBody,restored,sizeof(restored)) == strlen(draft) && !memcmp(restored,draft,strlen(draft)));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));

    NSDictionary *field = findPart(app,HGFilterShortcuts,0);
    NSDictionary *close = findPart(app,HGSidebar,HGToolShortcuts);
    assert(close && field && [field[@"x"] doubleValue] == inset && findPart(app,HGSidebar,HGToolSpaces));
    double top = [close[@"y"] doubleValue] - inset;
    dragDock(app,30,top - 4,30,top - 45);
    assert([findPart(app,HGFilterShortcuts,0)[@"y"] doubleValue] < top + 20);
    double edge = [close[@"x"] doubleValue] + [close[@"w"] doubleValue] + inset;
    dragDock(app,edge - 2,top + 40,edge + 32,top + 40);
    assert([findPart(app,HGFilterShortcuts,0)[@"w"] doubleValue] > [field[@"w"] doubleValue]);
    dragDock(app,edge + 30,top + 40,edge,top + 40);
    clickControl(app,shortcutAction(app,HGShortcutSelect));
    clickPart(app,HGChangeShortcut,-1);
    assert([findPart(app,HGCancelShortcut,0)[@"x"] doubleValue] > edge);
    clickPart(app,HGCancelShortcut,0);
    assert(hg_action(app,HGExpandDock,HGToolShortcuts,HGDockMain,0,0,0,0,NULL,0));
    assert(findPart(app,HGFilterShortcuts,0) && !findPart(app,HGSidebar,HGToolSpaces));
    assert(hg_action(app,HGRestoreDock,HGToolShortcuts,0,0,0,0,0,NULL,0));
    assert(findPart(app,HGSidebar,HGToolSpaces) && findPart(app,HGSidebar,HGToolShortcuts));

    // The panel title is a drag handle even though the list handles its own clicks.
    NSDictionary *title = nil;
    for (NSDictionary *p in parts(app)) {
        if ([p[@"op"] unsignedLongLongValue] == HGDockTool && [p[@"a"] unsignedLongLongValue] == HGToolShortcuts && [p[@"b"] boolValue]) title = p;
    }
    assert(title);
    dragDock(app,[title[@"x"] doubleValue] + 8,[title[@"y"] doubleValue] + 10,right,200);
    assert([findPart(app,HGFilterShortcuts,0)[@"x"] doubleValue] > edge && findPart(app,HGSidebar,HGToolSpaces));
    // A dock close commits the composition in the document exactly once.
    assert(!hg_text(app,HGTextBody,NULL,0));
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"한",3));
    clickPart(app,HGSidebar,HGToolShortcuts);
    assert(!findPart(app,HGFilterShortcuts,0) && !hg_query(app,HGMarkedLength) && hg_text(app,HGTextBody,NULL,0) == 3);
    assert(hg_action(app,HGUndo,0,0,0,0,0,0,NULL,0) && !hg_text(app,HGTextBody,NULL,0));
}

static void shortcutRailMoveChecks(uint64_t app) {
    clickPart(app,HGDockTool,HGToolShortcuts);
    clickPart(app,HGCreateEntryMenu,0);
    clickMenuItem(app,@"새 폴더…");
    const char *name = "새 이름 초안";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
    assert(hg_query(app,HGField) == HGNewCollection && hg_action(app,HGMoveDock,HGToolShortcuts,HGDockMain,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && !findPart(app,HGSidebar,HGToolSpaces) && findPart(app,HGFilterShortcuts,0));
    assert(hg_action(app,HGMoveDock,HGToolShortcuts,HGDockOther,0,0,0,0,NULL,0));
    clickPart(app,HGDockTool,HGToolSpaces);
    clickPart(app,HGCreateEntryMenu,0);
    clickMenuItem(app,@"새 폴더…");
    uint8_t restored[64];
    assert(hg_text(app,HGTextBody,restored,sizeof(restored)) == strlen(name) && !memcmp(restored,name,strlen(name)));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));

    // Moving an icon while both columns are hidden must not reveal either.
    assert(hg_action(app,HGShortcuts,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGToggleNavigation,0,0,0,0,0,0,NULL,0));
    NSDictionary *icon = findPart(app,HGDockTool,HGToolShortcuts);
    double right = [icon[@"x"] doubleValue] + 15, bottom = [icon[@"y"] doubleValue] + 14;
    dragDock(app,right,bottom,15,bottom);
    assert([findPart(app,HGDockTool,HGToolShortcuts)[@"x"] doubleValue] < 60 && !(hg_query(app,HGMainMenuState) & HGSidebarVisible));
    assert(hg_action(app,HGMoveDock,HGToolShortcuts,HGDockOther,0,0,0,0,NULL,0) && !(hg_query(app,HGMainMenuState) & HGSidebarVisible));
    assert(hg_action(app,HGToggleNavigation,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,HGSidebar,HGToolSpaces) && !findPart(app,HGSidebar,HGToolShortcuts));
}

void test_shortcut_prompt_dock(uint64_t app) {
    // Split another tool into Shortcuts from the menu, then repeat with the rail drag handle.
    assert(hg_action(app,HGDockBelow,HGToolFavorites,HGToolShortcuts,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGAddComment && findPart(app,HGSidebar,HGToolFavorites) && findPart(app,HGSidebar,HGToolShortcuts));
    assert(hg_action(app,HGExpandDock,HGToolFavorites,HGDockOther,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGAddComment && !findPart(app,HGSidebar,HGToolShortcuts));
    assert(hg_action(app,HGRestoreDock,HGToolFavorites,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGAddComment && findPart(app,HGSidebar,HGToolShortcuts));
    assert(hg_action(app,HGMoveDock,HGToolFavorites,HGDockMain,0,0,0,0,NULL,0));
    NSDictionary *icon = findPart(app,HGDockTool,HGToolFavorites);
    NSDictionary *field = findPart(app,HGFilterShortcuts,0);
    assert(icon && field);
    dragDock(app,[icon[@"x"] doubleValue] + 14,[icon[@"y"] doubleValue] + 14,
             [field[@"x"] doubleValue] + 20,[field[@"y"] doubleValue]);
    assert(hg_query(app,HGField) == HGAddComment && findPart(app,HGSidebar,HGToolFavorites) && findPart(app,HGSidebar,HGToolShortcuts));
    assert(hg_action(app,HGMoveDock,HGToolFavorites,HGDockMain,0,0,0,0,NULL,0));
    for (int i = 4; i >= 1; --i) assert(hg_action(app,HGReorderDock,HGToolFavorites,i,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGAddComment && findPart(app,HGSidebar,HGToolShortcuts));
}

static void shortcutPanelChecks(uint64_t app) {
    uint64_t first = hg_query(app,HGSelectionStart), length = hg_query(app,HGSelectionLength);
    assert(length && hg_action(app,HGShortcuts,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && !hg_query(app,HGRecordingShortcut) && !hg_shortcut_table(app));
    assert(!hg_action(app,HGShortcutOptions,8,HGShortcutGroup,0,0,0,0,NULL,0));
    assert(!hg_action(app,HGShortcutOptions,1,30,0,0,0,0,NULL,0));
    clickPart(app,HGFilterShortcuts,0);
    assert(hg_action(app,HGVisualMove,HGVisualUp,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    assert(!hg_action(app,HGSidebar,HGToolShortcuts,4,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    const char *missing = "no_such_command_9281";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)missing,strlen(missing)));
    assert(!shortcutAction(app,HGShortcutSelect));
    assert(hg_action(app,HGKeyStroke,HGKeyCommand,0,0,0,0,0,(const uint8_t *)"\uF701",3) && hg_query(app,HGField) == HGFilterShortcuts);
    assert(hg_action(app,HGVisualMove,HGVisualDown,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    assert(hg_action(app,HGTab,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    assert(hg_action(app,HGDeleteBackward,UINT64_MAX,0,0,0,0,0,NULL,0));
    clickControl(app,shortcutAction(app,HGShortcutAll));
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"굵",3));
    assert(hg_action(app,HGFocus,NO,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGFocus,YES,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && shortcutAction(app,HGShortcutAll));
    assert(hg_query(app,HGSelectionStart) == first && hg_query(app,HGSelectionLength) == length);
    clickControl(app,shortcutAction(app,HGShortcutAll));
    clickControl(app,shortcutAction(app,HGShortcutBody));
    NSDictionary *bold = shortcutAction(app,HGShortcutSelect);
    assert([bold[@"label"] hasPrefix:@"굵게"] && [bold[@"h"] doubleValue] == 22);
    clickControl(app,bold);
    assert(!hg_query(app,HGRecordingShortcut) && !hg_shortcut_table(app));
    NSDictionary *change = findPart(app,HGChangeShortcut,-1);
    clickControl(app,change);
    assert(hg_query(app,HGRecordingShortcut) && !findPart(app,HGInlineStyle,HGStyleBold));
    NSDictionary *cancel = findPart(app,HGCancelShortcut,0);
    assert(cancel && [cancel[@"x"] doubleValue] < [change[@"x"] doubleValue]);
    double x = [cancel[@"x"] doubleValue], y = [cancel[@"y"] doubleValue] - 85;
    assert(hg_action(app,HGMouseDown,1,0,0,0,x,y,NULL,0) && hg_action(app,HGMouseUp,0,0,0,0,x,y,NULL,0));
    assert(hg_query(app,HGRecordingShortcut) && hg_query(app,HGSelectionStart) == first && hg_query(app,HGSelectionLength) == length);
    assert(hg_action(app,HGKeyStroke,HGKeyCommand,0,0,0,0,0,(const uint8_t *)"c",1));
    assert(![shortcutAction(app,HGShortcutSave)[@"enabled"] boolValue]);
    clickControl(app,cancel);
    assert(!hg_query(app,HGRecordingShortcut) && hg_query(app,HGSelectionStart) == first && hg_query(app,HGSelectionLength) == length);
    assert(hg_action(app,HGKeyStroke,HGKeyCommand,0,0,0,0,0,(const uint8_t *)"b",1));
    assert([findPart(app,HGInlineStyle,HGStyleBold)[@"selected"] boolValue]);
    assert(hg_action(app,HGKeyStroke,HGKeyCommand,0,0,0,0,0,(const uint8_t *)"b",1));
    // A click where the now-hidden toolbar was must not change formatting.
    NSDictionary *hiddenBold = findPart(app,HGInlineStyle,HGStyleBold);
    clickPart(app,HGFilterShortcuts,0);
    assert(!findPart(app,HGInlineStyle,HGStyleBold));
    clickControl(app,hiddenBold);
    assert(!hg_query(app,HGField) && hg_action(app,HGSelect,first,length,UINT64_MAX,0,0,0,NULL,0));
    assert(![findPart(app,HGInlineStyle,HGStyleBold)[@"selected"] boolValue]);
    clickPart(app,HGFilterShortcuts,0);
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"굵",3));
    clickControl(app,shortcutAction(app,HGShortcutBody));
    clickControl(app,shortcutAction(app,HGShortcutAll));
    clickPart(app,HGSidebar,HGToolShortcuts);
    assert(!findPart(app,HGFilterShortcuts,0) && !hg_query(app,HGField) && hg_query(app,HGSelectionStart) == first && hg_query(app,HGSelectionLength) == length);
}

void test_selection_toolbar(uint64_t app) {
    shortcutPanelChecks(app);
    NSDictionary *bold = findPart(app,HGInlineStyle,HGStyleBold);
    assert(bold && ![bold[@"selected"] boolValue]);
    uint64_t first = hg_query(app,HGSelectionStart), length = hg_query(app,HGSelectionLength);
    clickPart(app,HGInlineStyle,HGStyleBold);
    assert([findPart(app,HGInlineStyle,HGStyleBold)[@"selected"] boolValue]);
    assert(hg_query(app,HGSelectionStart) == first && hg_query(app,HGSelectionLength) == length);
    clickPart(app,HGFormatMenu,0);
    assert(findPart(app,HGSetStyle,HGStyleBody) && findPart(app,HGSetStyle,HGStyleHeading6) && ![findPart(app,HGSetStyle,HGStyleCodeBlock)[@"enabled"] boolValue]);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,HGSetStyle,HGStyleHeading6) && findPart(app,HGInlineStyle,HGStyleBold));
    assert([findPart(app,HGFormatMenu,0)[@"focused"] boolValue]);
    assert(hg_query(app,HGSelectionStart) == first && hg_query(app,HGSelectionLength) == length);
}

static void modalChecks(uint64_t app) {
    uint64_t doc = hg_query(app,HGDocument);
    assert(hg_action(app,HGPalette,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,HGAccount,-1) && !findPart(app,HGDockTool,-1));
    assert([findPart(app,HGSubmit,1)[@"label"] isEqualToString:@"설정…"]);
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"한",3));
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGPalette);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGPalette,0,0,0,0,0,0,NULL,0));
    clickPart(app,HGShortcuts,-1);
    assert(hg_query(app,HGRecordingShortcut) && !hg_query(app,HGField));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGRecordingShortcut) && hg_query(app,HGField) == HGPalette);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGShortcuts,0,0,0,0,0,0,NULL,0) && !hg_query(app,HGField));
    assert(findPart(app,HGDockTool,-1) && !hg_shortcut_table(app));
    clickPart(app,HGFilterShortcuts,0);
    assert(hg_query(app,HGField) == HGFilterShortcuts);
    assert(hg_action(app,HGVisualMove,HGVisualDown,0,0,0,0,0,NULL,0) && !hg_query(app,HGField));
    // Command-Down enters the same visible list as Down, including with a filter.
    clickPart(app,HGFilterShortcuts,0);
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)"굵게",6));
    assert(hg_action(app,HGKeyStroke,HGKeyCommand,0,0,0,0,0,(const uint8_t *)"\uF701",3) && hg_shortcut_table(app));
    assert([shortcutAction(app,HGShortcutSelect)[@"label"] hasPrefix:@"굵게"]);
    clickControl(app,shortcutAction(app,HGShortcutAll));
    assert(hg_query(app,HGField) == HGFilterShortcuts);
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"설",3));
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    const char *search = "정";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)search,strlen(search)));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0) && !hg_query(app,HGField));
    assert(findPart(app,HGFilterShortcuts,0) && !hg_shortcut_table(app));
    assert([shortcutAction(app,HGShortcutSelect)[@"label"] containsString:@"설정"]);
    clickControl(app,shortcutAction(app,HGShortcutAll));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0) && !hg_query(app,HGField));
    assert(hg_action(app,HGSidebar,HGToolShortcuts,HGPanelHide,0,0,0,0,NULL,0) && !findPart(app,HGFilterShortcuts,0));
    assert(hg_query(app,HGDocument) == doc && findPart(app,HGAccount,HGAccountRoot));
    assert(hg_action(app,HGSetting,HGSettingReplacements,0,0,0,0,0,NULL,0));
    assert(![findPart(app,HGSetting,HGSettingReplacementInput)[@"enabled"] boolValue]);
    clickPart(app,HGSetting,HGSettingReplacementOutput);
    assert(hg_query(app,HGField) == HGEditReplacement);
    clickPart(app,HGDismiss,0);
    assert(!hg_query(app,HGField) && hg_query(app,HGDocument) == doc);
}

static void paneMenuChecks(uint64_t app) {
    uint64_t tab = hg_query(app,HGCurrentTab), count = hg_query(app,HGTabCount);
    assert(hg_action(app,HGNewTab,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,HGPaneItem,0) && !findPart(app,HGTabList,0));
    assert(hg_action(app,HGVisualMove,HGVisualDown,0,0,0,0,0,NULL,0));
    assert([findPart(app,HGPaneItem,0)[@"selected"] boolValue]);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGCurrentTab) == tab && hg_query(app,HGTabCount) == count);
    assert(!findPart(app,HGTabList,0) && !findPart(app,HGNewTab,0));
    assert(hg_action(app,HGTabList,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,HGPaneItem,0));
    assert(hg_action(app,HGMouseDown,1,0,0,0,3,3,NULL,0));
    assert(!findPart(app,HGPaneItem,0) && hg_query(app,HGCurrentTab) == tab);
    NSDictionary *activeTab = findPart(app,HGSelectTab,(NSInteger)tab);
    assert(activeTab);
    double x = [activeTab[@"x"] doubleValue] + 12;
    assert(hg_action(app,HGContextMenu,0,0,0,0,x,20,NULL,0));
    assert([findPart(app,HGPaneItem,0)[@"label"] containsString:@"닫기"]);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGCurrentTab) == tab && hg_query(app,HGTabCount) == count);
}

static void entryActions(uint64_t app) {
    uint64_t doc = hg_query(app,HGDocument), tab = hg_query(app,HGCurrentTab);
    assert(hg_action(app,HGChooseFile,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGEffect) == HGEffectChooseFile);
    assert(hg_action(app,HGClearEffect,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,HGNewCollection,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,HGSubmit,0) && ![findPart(app,HGSubmit,0)[@"enabled"] boolValue]);
    assert([findPart(app,HGDismiss,0)[@"enabled"] boolValue]);
    assert(!hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGNewCollection);
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"테",3));
    assert(!hg_action(app,HGSubmit,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGNewCollection);
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGNewCollection && !hg_query(app,HGMarkedLength));
    assert([findPart(app,HGSubmit,0)[@"enabled"] boolValue]);
    assert([findPart(app,HGDismiss,0)[@"enabled"] boolValue]);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && !findPart(app,HGToggleCollection,-1));
    assert(hg_query(app,HGDocument) == doc && hg_query(app,HGCurrentTab) == tab);
}

static void blankSearchChecks(uint64_t app, const char *body) {
    assert(!findPart(app,HGRecentDocument,-1) && !findPart(app,HGRecallSearch,-1));
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)body,strlen(body)));
    clickPart(app,HGClearSearch,0);
    assert(!hg_query(app,HGFindResultCount) && !findPart(app,HGRecentDocument,-1) && !findPart(app,HGRecallSearch,-1));
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)"   ",3));
    assert(!hg_query(app,HGFindResultCount) && !findPart(app,HGRecentDocument,-1) && !findPart(app,HGRecallSearch,-1));
    clickPart(app,HGTogglePreview,0);
    assert([findPart(app,HGTogglePreview,0)[@"label"] isEqualToString:@"검색 기록 닫기"]);
    clickPart(app,HGTogglePreview,0);
    assert([findPart(app,HGTogglePreview,0)[@"label"] isEqualToString:@"검색 기록"]);
    assert(!findPart(app,HGRecentDocument,-1) && !findPart(app,HGRecallSearch,-1));
    clickPart(app,HGClearSearch,0);
}

static uint64_t spaceTreeChecks(uint64_t app) {
    uint64_t document = hg_query(app, HGDocument), tab = hg_query(app, HGCurrentTab);
    assert(document && findPart(app,HGOpenDocument,document));
    assert(hg_action(app,HGNewDocument,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGNewDocument);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    clickPart(app,HGCreateEntryMenu,0);
    clickMenuItem(app,@"새 문서");
    uint64_t direct = hg_query(app,HGDocument);
    assert(direct && direct != document && findPart(app,HGOpenDocument,direct));
    assert(hg_action(app,HGCloseTab,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && hg_query(app,HGDocument) == document && hg_query(app,HGCurrentTab) == tab);
    // Retired explorer toolbar codes must stay absent from the wire snapshot.
    for (NSInteger op = 713; op <= 716; ++op) assert(!findPart(app,op,-1));
    clickPart(app,HGSpaceHeader,0);
    assert(!findPart(app,HGOpenDocument,document) && hg_query(app,HGCurrentTab) == tab);
    clickPart(app,HGSpaceHeader,0);
    assert(findPart(app,HGOpenDocument,document) && !findPart(app,HGNewWorkspace,0));
    clickPart(app,HGCreateEntryMenu,0);
    clickMenuItem(app,@"새 폴더…");
    assert(hg_query(app,HGField) == HGNewCollection && hg_query(app,HGDocument) == document);
    const char *name = "독서";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0));
    NSInteger folder = [findPart(app,HGToggleCollection,-1)[@"a"] integerValue];
    assert(folder > 0);
    assert(!findPart(app,HGRevealDocument,0));
    clickPart(app,HGCreateEntryMenu,folder);
    clickMenuItem(app,@"새 폴더…");
    assert(hg_query(app,HGField) == HGNewCollection);
    const char *child = "소설";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)child,strlen(child)));
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && hg_query(app,HGDocument) == document);
    NSInteger nested = 0;
    for (NSDictionary *row in parts(app)) {
        if ([row[@"op"] integerValue] == HGToggleCollection && [row[@"label"] isEqualToString:@"소설"]) {
            nested = [row[@"a"] integerValue];
        }
    }
    assert(nested && nested != folder && findPart(app,HGCreateEntryMenu,nested));
    clickPart(app,HGOpenDocument,document);
    assert(![findPart(app,HGToggleCollection,folder)[@"selected"] boolValue]);
    clickPart(app,HGCreateEntryMenu,folder);
    clickMenuItem(app,@"새 문서");
    uint64_t created = hg_query(app,HGDocument);
    assert(created && created != document && !hg_query(app,HGField) && findPart(app,HGOpenDocument,created));
    assert(hg_action(app,HGShortcuts,0,0,0,0,0,0,NULL,0));
    clickPart(app,HGToggleCollection,folder);
    assert(hg_query(app,HGExplorerScope));
    clickPart(app,HGFilterShortcuts,0);
    clickControl(app,shortcutAction(app,HGShortcutBody));
    assert(!hg_query(app,HGExplorerScope) && !hg_query(app,HGField));
    clickPart(app,HGSidebar,HGToolShortcuts);
    assert(!findPart(app,HGOpenDocument,created) && findPart(app,HGOpenDocument,document));
    assert(findPart(app,HGOpenDocument,direct) && !findPart(app,HGToggleCollection,nested));
    clickPart(app,HGToggleCollection,folder);
    assert(findPart(app,HGToggleCollection,nested));
    clickPart(app,HGOpenDocument,document);
    assert(hg_query(app,HGCurrentTab) == tab && hg_query(app,HGDocument) == document && !hg_query(app,HGExplorerScope));
    clickPart(app,HGOpenDocument,created);
    assert(hg_query(app,HGDocument) == created && !hg_query(app,HGExplorerScope));
    const char *body = "바로 쓰기";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)body,strlen(body)));
    uint8_t text[64];
    assert(hg_text(app,HGTextBody,text,sizeof(text)) == strlen(body) && !memcmp(text,body,strlen(body)));
    assert(hg_action(app,HGCloseTab,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGCurrentTab) == tab && findPart(app,HGOpenDocument,created));
    clickPart(app,HGDockTool,HGToolSpaces);
    assert(!findPart(app,HGSpaceHeader,0) && !findPart(app,HGOpenDocument,document));
    clickPart(app,HGDockTool,HGToolSpaces);
    clickPart(app,HGDockTool,HGToolSearch);
    assert(hg_query(app,HGField) == HGSearch);
    if (findPart(app,HGClearSearch,0)) clickPart(app,HGClearSearch,0);
    blankSearchChecks(app,body);
    assert(hg_action(app,HGFindOption,HGFindCurrentDocument,0,0,0,0,0,NULL,0));
    blankSearchChecks(app,body);
    assert(hg_action(app,HGSearch,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGCurrentTab) == tab && hg_query(app,HGDocument) == document);
    clickPart(app,HGSidebar,HGToolSearch);
    assert(findPart(app,HGOpenDocument,document) && hg_query(app,HGDocument) == document);
    return (uint64_t)folder;
}

uint64_t test_control_events(uint64_t app) {
    workspacePopoverChecks(app);
    shortcutDockChecks(app);
    shortcutRailMoveChecks(app);
    galleryChecks(app);
    modalChecks(app);
    paneMenuChecks(app);
    entryActions(app);
    uint64_t collection = spaceTreeChecks(app);
    NSDictionary *tab = findPart(app,HGSelectTab,(NSInteger)hg_query(app,HGCurrentTab));
    assert(tab && hg_title_drag(app, 144, 20) && !hg_title_drag(app, [tab[@"x"] doubleValue] + 12, 20));
    NSDictionary *account = findPart(app,HGAccount,HGAccountRoot);
    double center = [account[@"x"] doubleValue] + 17;
    assert(account && !hg_navigation_hit(app, center, 20) && !hg_title_drag(app, center, 20));
    assert(hg_navigation_hit(app, 101, 20) && !hg_title_drag(app, 101, 20));
    assert(hg_navigation_hit(app, 127, 20) && !hg_title_drag(app, 127, 20));
    assert(!hg_title_drag(app, 144, 40));
    assert(!focused(app) && command(app,HGControlNextGroup));
    assert([focused(app)[@"group"] unsignedLongLongValue] == 1);
    assert(command(app,HGControlFirst));
    assert([focused(app)[@"op"] unsignedLongLongValue] == HGAccount);
    assert(command(app,HGControlNextGroup));
    assert([focused(app)[@"group"] unsignedLongLongValue] == 2);
    assert(command(app,HGControlPreviousGroup) && command(app,HGControlActivate) && findPart(app,HGAccount,HGAccountAppearance));
    assert(!focused(app));
    clickPart(app,HGAccount,HGAccountAppearance);
    assert(findPart(app,HGSetting,HGSettingSystem) && findPart(app,HGSetting,HGSettingLight) && findPart(app,HGSetting,HGSettingDark));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    // Escape returns from the appearance submenu before closing the account menu.
    assert(findPart(app,HGAccount,HGAccountAppearance) && !findPart(app,HGAccount,HGAccountRoot));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,HGAccount,HGAccountRoot));
    NSArray *items = parts(app);
    NSUInteger i = 0;
    for (NSDictionary *p in items) {
        if ([p[@"op"] integerValue] != HGAccount) { ++i; continue; }
        NSData *name = [p[@"label"] dataUsingEncoding:NSUTF8StringEncoding];
        assert(!hg_action(app,HGActivateControl,i,HGAccount,0,0,0,0,(const uint8_t *)"old",3));
        assert(hg_action(app,HGActivateControl,i,HGAccount,0,0,0,0,name.bytes,name.length));
        assert(findPart(app,HGAccount,HGAccountAppearance));
        assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
        break;
    }
    assert(i < items.count);
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"ㅎ",3));
    // A leftover move from a canceled handle must not commit the composition.
    assert(!hg_action(app,HGDrag,0,0,0,0,230,150,NULL,0));
    assert(hg_query(app,HGMarkedStart) != UINT64_MAX && hg_query(app,HGMarkedLength) == 1);
    assert(!command(app,HGControlNextGroup) && !hg_query(app,HGControlsActive));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    return collection;
}
