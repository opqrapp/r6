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

void clickPart(uint64_t handle, HGAction op, NSInteger arg) {
    NSDictionary *p = findPart(handle,op,arg);
    if (!p || ![p[@"enabled"] boolValue]) fprintf(stderr, "클릭 실패 op=%ld arg=%ld\n", (long)op, (long)arg);
    assert(p && [p[@"enabled"] boolValue]);
    double x = [p[@"x"] doubleValue] + [p[@"w"] doubleValue] * 0.5;
    double y = [p[@"y"] doubleValue] + [p[@"h"] doubleValue] * 0.5;
    assert(hg_action(handle,HGMouseDown,1,0,0,0,x,y,NULL,0));
    assert(hg_action(handle,HGMouseUp,0,0,0,0,x,y,NULL,0));
}

static void workspacePopoverChecks(uint64_t app) {
    uint64_t document = hg_query(app,HGDocument), tab = hg_query(app,HGCurrentTab);
    uint64_t start = hg_query(app,HGSelectionStart), length = hg_query(app,HGSelectionLength);
    assert(document && tab && !findPart(app,HGNewWorkspace,0));
    // The window's organization is the only owner, even when the account
    // manages another one. A name alone enables creation.
    for (uint64_t count = 1; count <= 2; ++count) {
        assert(test_workspace_account(count));
        assert(hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0));
        clickPart(app,HGNewWorkspace,0);
        assert(hg_query(app,HGField) == HGCreateWorkspace && hg_query(app,HGDocument) == document);
        NSDictionary *picker = findPart(app,HGWorkspaceOwner,-1);
        assert(!picker || ![picker[@"enabled"] boolValue]);
        assert([findPart(app,HGDismiss,0)[@"enabled"] boolValue]);
        NSDictionary *create = findPart(app,HGSubmit,0);
        assert(create && ![create[@"enabled"] boolValue]);
        const char *name = "세미나";
        assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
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

void test_selection_toolbar(uint64_t app) {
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
    assert(hg_action(app,HGShortcuts,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    assert(hg_action(app,HGVisualMove,HGVisualDown,0,0,0,0,0,NULL,0) && !hg_query(app,HGField));
    clickPart(app,HGFilterShortcuts,0);
    assert(hg_query(app,HGField) == HGFilterShortcuts);
    const char *search = "설정";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)search,strlen(search)));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGFilterShortcuts);
    clickPart(app,HGDismiss,0);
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
    clickPart(app,HGMoreMenu,0);
    assert(![findPart(app,HGPaneItem,0)[@"enabled"] boolValue]);
    assert(hg_action(app,HGVisualMove,HGVisualDown,0,0,0,0,0,NULL,0));
    assert([findPart(app,HGPaneItem,1)[@"selected"] boolValue]);
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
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
    assert(!findPart(app,HGSubmit,0) && !findPart(app,HGDismiss,0));
    assert(!hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0) && hg_query(app,HGField) == HGNewCollection);
    assert(hg_action(app,HGMark,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"테",3));
    assert(!hg_action(app,HGSubmit,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGNewCollection);
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,HGField) == HGNewCollection && !hg_query(app,HGMarkedLength));
    assert(!findPart(app,HGSubmit,0) && !findPart(app,HGDismiss,0));
    assert(hg_action(app,HGCancel,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && !findPart(app,HGToggleCollection,-1));
    assert(hg_query(app,HGDocument) == doc && hg_query(app,HGCurrentTab) == tab);
}

static uint64_t spaceTreeChecks(uint64_t app) {
    uint64_t document = hg_query(app, HGDocument), tab = hg_query(app, HGCurrentTab);
    assert(document && findPart(app,HGOpenDocument,document));
    assert(!hg_action(app,HGNewDocument,0,0,0,0,0,0,NULL,0));
    assert(!hg_action(app,HGNewDocument,0,HGCreateNumbered,0,0,0,0,NULL,0));
    assert(!hg_query(app,HGField) && hg_query(app,HGDocument) == document && hg_query(app,HGCurrentTab) == tab);
    // Retired explorer toolbar codes must stay absent from the wire snapshot.
    for (NSInteger op = 713; op <= 716; ++op) assert(!findPart(app,op,-1));
    clickPart(app,HGSpaceHeader,0);
    assert(!findPart(app,HGOpenDocument,document) && hg_query(app,HGCurrentTab) == tab);
    clickPart(app,HGSpaceHeader,0);
    assert(findPart(app,HGOpenDocument,document) && !findPart(app,HGNewWorkspace,0));
    clickPart(app,HGNewCollection,0);
    assert(hg_query(app,HGField) == HGNewCollection && hg_query(app,HGDocument) == document);
    const char *name = "독서";
    assert(hg_action(app,HGInsert,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
    assert(hg_action(app,HGNewline,0,0,0,0,0,0,NULL,0));
    NSInteger folder = [findPart(app,HGToggleCollection,-1)[@"a"] integerValue];
    assert(folder > 0);
    assert(!findPart(app,HGRevealDocument,0));
    assert(!hg_action(app,HGNewCollection,(uint64_t)folder,1,0,0,0,0,NULL,0) && !hg_query(app,HGField));
    clickPart(app,HGOpenDocument,document);
    assert(![findPart(app,HGToggleCollection,folder)[@"selected"] boolValue]);
    clickPart(app,HGNewDocument,folder);
    uint64_t created = hg_query(app,HGDocument);
    assert(created && created != document && !hg_query(app,HGField) && findPart(app,HGOpenDocument,created));
    clickPart(app,HGToggleCollection,folder);
    assert(!findPart(app,HGOpenDocument,created) && findPart(app,HGOpenDocument,document));
    clickPart(app,HGToggleCollection,folder);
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
    assert(findPart(app,HGRecentDocument,tab));
    clickPart(app,HGTogglePreview,0);
    assert(!findPart(app,HGRecentDocument,tab));
    clickPart(app,HGTogglePreview,0);
    clickPart(app,HGRecentDocument,tab);
    assert(!hg_query(app,HGField) && hg_query(app,HGCurrentTab) == tab && hg_query(app,HGDocument) == document);
    clickPart(app,HGSidebar,HGToolSearch);
    assert(findPart(app,HGOpenDocument,document) && hg_query(app,HGDocument) == document);
    return (uint64_t)folder;
}

uint64_t test_control_events(uint64_t app) {
    workspacePopoverChecks(app);
    galleryChecks(app);
    modalChecks(app);
    paneMenuChecks(app);
    entryActions(app);
    uint64_t collection = spaceTreeChecks(app);
    NSDictionary *tab = findPart(app,HGSelectTab,(NSInteger)hg_query(app,HGCurrentTab));
    assert(tab && hg_title_drag(app, 89, 20) && !hg_title_drag(app, [tab[@"x"] doubleValue] + 12, 20));
    assert(!hg_title_drag(app, 89, 40));
    assert(!focused(app) && command(app,HGControlNextGroup));
    assert([focused(app)[@"group"] unsignedLongLongValue] == 1);
    assert(command(app,HGControlLast));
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
