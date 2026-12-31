#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import "outline.h"
#import <assert.h>

extern bool test_workspace_account(uint64_t count);

static NSArray *parts(uint64_t app) {
    uint8_t header[1];
    uint64_t length = hg_text(app,71,header,1);
    assert(length > 2 && length < 1024 * 1024);
    NSMutableData *data = [NSMutableData dataWithLength:length];
    assert(hg_text(app,71,data.mutableBytes,length) == length);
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

static BOOL command(uint64_t app, uint64_t key) {
    return hg_action(app,660,key,0,0,0,0,0,NULL,0);
}

static NSDictionary *findPart(uint64_t handle, NSInteger op, NSInteger arg) {
    for (NSDictionary *item in parts(handle)) {
        if ([item[@"op"] integerValue] == op && (arg < 0 || [item[@"a"] integerValue] == arg)) return item;
    }
    return nil;
}

static void clickControl(uint64_t handle, NSDictionary *p) {
    assert(p && [p[@"enabled"] boolValue]);
    double x = [p[@"x"] doubleValue] + [p[@"w"] doubleValue] * 0.5;
    double y = [p[@"y"] doubleValue] + [p[@"h"] doubleValue] * 0.5;
    assert(hg_action(handle,20,1,0,0,0,x,y,NULL,0));
    assert(hg_action(handle,22,0,0,0,0,x,y,NULL,0));
}

static void clickPart(uint64_t handle, NSInteger op, NSInteger arg) {
    NSDictionary *p = findPart(handle,op,arg);
    if (!p || ![p[@"enabled"] boolValue]) fprintf(stderr, "클릭 실패 op=%ld arg=%ld\n", (long)op, (long)arg);
    clickControl(handle,p);
}

static void workspacePopoverChecks(uint64_t app) {
    uint64_t document = hg_query(app,9), tab = hg_query(app,23);
    uint64_t start = hg_query(app,0), length = hg_query(app,1);
    assert(document && tab && !findPart(app,155,0));
    for (uint64_t count = 1; count <= 2; ++count) {
        assert(test_workspace_account(count));
        assert(hg_action(app,30,0,0,0,0,0,0,NULL,0));
        clickPart(app,155,0);
        assert(hg_query(app,13) == 540 && hg_query(app,9) == document);
        NSDictionary *picker = findPart(app,546,0);
        assert(count == 1 ? !picker : [picker[@"enabled"] boolValue]);
        assert([findPart(app,114,0)[@"enabled"] boolValue]);
        NSDictionary *create = findPart(app,128,0);
        assert(create && ![create[@"enabled"] boolValue]);
        const char *name = "세미나";
        assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
        assert(hg_action(app,130,0,0,0,0,0,0,NULL,0) && !hg_query(app,13));
        assert(hg_action(app,109,14,2,0,0,0,0,NULL,0));
        clickPart(app,155,0);
        uint8_t resumed[32];
        assert(hg_text(app,0,resumed,sizeof(resumed)) == strlen(name) && !memcmp(resumed,name,strlen(name)));
        create = findPart(app,128,0);
        assert(create && [create[@"enabled"] boolValue] == (count == 1));
        assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
        assert(!hg_query(app,13) && hg_query(app,9) == document && hg_query(app,23) == tab);
        assert(hg_query(app,0) == start && hg_query(app,1) == length);
    }
    assert(test_workspace_account(0));
    assert(hg_action(app,30,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,155,0));
}

static void galleryChecks(uint64_t app) {
    uint64_t doc = hg_query(app,9), mode = hg_query(app,70);
    assert(hg_action(app,662,0,0,0,0,0,0,NULL,0) && hg_query(app,12) == 662);
    assert(hg_action(app,34,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,113,0,0,0,0,0,0,NULL,0));
    NSData *query = [@"컴포넌트" dataUsingEncoding:NSUTF8StringEncoding];
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,query.bytes,query.length));
    assert(hg_action(app,8,0,0,0,0,0,0,NULL,0) && hg_query(app,12) == 662);
    assert(hg_action(app,34,0,0,0,0,0,0,NULL,0) && hg_query(app,13) == 0);
    uint64_t g = hg_gallery_open();
    assert(g && hg_query(g,74) && !hg_gallery_close(app));
    assert(hg_action(g,16,0,0,0,0,786,584,NULL,0));
    assert(hg_render(g,1) && hg_query(g,24) == 2);
    for (NSDictionary *p in parts(g)) {
        assert([p[@"x"] doubleValue] >= 0 && [p[@"x"] doubleValue] + [p[@"w"] doubleValue] <= 787);
        assert([p[@"y"] doubleValue] >= 0 && [p[@"y"] doubleValue] + [p[@"h"] doubleValue] <= 584);
    }
    clickPart(g,118,22);
    assert(hg_query(g,70) == 2 && hg_query(g,15));
    clickPart(g,118,1);
    assert(hg_query(g,72));
    clickPart(g,663,0);
    assert(![findPart(g,128,1)[@"enabled"] boolValue]);
    clickPart(g,110,1);
    assert([findPart(g,110,1)[@"selected"] boolValue]);
    clickPart(g,665,21);
    assert([findPart(g,665,21)[@"selected"] boolValue]);
    clickPart(g,500,5);
    assert([findPart(g,500,5)[@"label"] isEqualToString:@"인박스"]);
    clickPart(g,101,-1);
    assert(hg_query(g,24) == 1);
    clickPart(g,106,-1);
    assert(hg_query(g,24) == 2);
    clickPart(g,126,-1);
    assert(hg_action(g,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"ㄴ",3));
    assert(!command(g,1));
    assert(hg_action(g,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)"노트",6));
    assert(findPart(g,100,2) && !findPart(g,100,1));
    clickPart(g,519,0);
    assert(findPart(g,100,1));
    clickPart(g,664,1);
    assert(!hg_action(g,115,0,0,0,0,0,0,NULL,0));
    assert(command(g,1) && command(g,1) && command(g,3) && command(g,7));
    assert(hg_query(g,70) == 1);
    clickPart(g,662,0);
    assert(!hg_query(g,72) && !hg_query(g,70) && hg_render(g,1));
    assert(hg_gallery_close(g) && !hg_gallery_close(g));
    assert(hg_query(app,9) == doc && hg_query(app,70) == mode && !hg_query(app,12));
}

static NSDictionary *shortcutAction(uint64_t app, NSInteger code) {
    for (NSDictionary *p in parts(app)) {
        if ([p[@"op"] integerValue] == 269 && [p[@"b"] integerValue] == code) return p;
    }
    return nil;
}

static void dragDock(uint64_t app, double x, double y, double toX, double toY) {
    assert(hg_action(app,20,1,0,0,0,x,y,NULL,0));
    assert(hg_action(app,21,0,0,0,0,toX,toY,NULL,0));
    assert(hg_action(app,22,0,0,0,0,toX,toY,NULL,0));
}

static void shortcutDockChecks(uint64_t app) {
    NSDictionary *icon = findPart(app,500,14);
    assert([icon[@"label"] isEqualToString:@"단축키"] && ![icon[@"selected"] boolValue]);
    double right = [icon[@"x"] doubleValue] + 15, bottom = [icon[@"y"] doubleValue] + 14;
    clickControl(app,icon);
    assert([findPart(app,500,14)[@"selected"] boolValue] && findPart(app,260,0));
    NSDictionary *search = findPart(app,260,0);
    double border = [search[@"x"] doubleValue] - 10;
    clickControl(app,search);
    // One point inside the document still belongs to the panel's resize grip.
    dragDock(app,border - 1,200,border - 32,200);
    assert([findPart(app,260,0)[@"x"] doubleValue] < border && !hg_query(app,13));
    dragDock(app,border - 31,200,border,200);
    clickControl(app,icon);
    assert(!findPart(app,260,0));

    // A new collection temporarily covers Settings with the explorer. Both the
    // menu and the drag must split the visible panel before dismissing the draft.
    const char *draft = "새 컬렉션 초안";
    clickPart(app,500,6);
    assert(hg_action(app,116,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)draft,strlen(draft)));
    assert(findPart(app,109,1) && hg_action(app,505,14,1,0,0,0,0,NULL,0));
    assert(!hg_query(app,13) && findPart(app,109,1) && findPart(app,260,0));
    assert(hg_action(app,503,14,1,0,0,0,0,NULL,0));
    clickPart(app,109,14);
    clickPart(app,500,6);
    assert(hg_action(app,116,0,0,0,0,0,0,NULL,0));
    uint8_t restored[64];
    assert(hg_text(app,0,restored,sizeof(restored)) == strlen(draft) && !memcmp(restored,draft,strlen(draft)));
    dragDock(app,right,bottom,30,bottom - 50);
    assert(!hg_query(app,13) && hg_action(app,116,0,0,0,0,0,0,NULL,0));
    assert(hg_text(app,0,restored,sizeof(restored)) == strlen(draft) && !memcmp(restored,draft,strlen(draft)));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));

    // Resize both separators.
    NSDictionary *field = findPart(app,260,0);
    assert(field && [field[@"x"] doubleValue] < 50 && findPart(app,109,1));
    double top = [field[@"y"] doubleValue] - 45;
    dragDock(app,30,top - 4,30,top - 45);
    assert([findPart(app,260,0)[@"y"] doubleValue] < top + 20);
    NSDictionary *close = findPart(app,109,14);
    double edge = [close[@"x"] doubleValue] + [close[@"w"] doubleValue] + 6;
    dragDock(app,edge - 2,top + 40,edge + 32,top + 40);
    assert([findPart(app,260,0)[@"w"] doubleValue] > [field[@"w"] doubleValue]);
    dragDock(app,edge + 30,top + 40,edge,top + 40);
    clickControl(app,shortcutAction(app,2));
    clickPart(app,262,-1);
    assert([findPart(app,132,0)[@"x"] doubleValue] > edge);
    clickPart(app,132,0);
    assert(hg_action(app,503,14,0,0,0,0,0,NULL,0));
    assert(findPart(app,260,0) && !findPart(app,109,1));
    assert(hg_action(app,502,14,0,0,0,0,0,NULL,0));
    assert(findPart(app,109,1) && findPart(app,109,14));

    // The panel title is a drag handle even though the list handles its own clicks.
    NSDictionary *title = nil;
    for (NSDictionary *p in parts(app)) {
        if ([p[@"op"] integerValue] == 500 && [p[@"a"] integerValue] == 14 && [p[@"b"] boolValue]) title = p;
    }
    assert(title);
    dragDock(app,[title[@"x"] doubleValue] + 8,[title[@"y"] doubleValue] + 10,right,200);
    assert([findPart(app,260,0)[@"x"] doubleValue] > edge && findPart(app,109,1));
    // A dock close commits the composition in the document exactly once.
    assert(!hg_text(app,0,NULL,0));
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"한",3));
    clickPart(app,109,14);
    assert(!findPart(app,260,0) && !hg_query(app,3) && hg_text(app,0,NULL,0) == 3);
    assert(hg_action(app,6,0,0,0,0,0,0,NULL,0) && !hg_text(app,0,NULL,0));
}

static void shortcutRailMoveChecks(uint64_t app) {
    clickPart(app,500,14);
    clickPart(app,116,0);
    const char *name = "새 이름 초안";
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
    assert(hg_query(app,13) == 116 && hg_action(app,506,14,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,13) && !findPart(app,109,1) && findPart(app,260,0));
    assert(hg_action(app,506,14,1,0,0,0,0,NULL,0));
    clickPart(app,500,1);
    clickPart(app,116,0);
    uint8_t restored[64];
    assert(hg_text(app,0,restored,sizeof(restored)) == strlen(name) && !memcmp(restored,name,strlen(name)));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));

    // Moving an icon while both columns are hidden must not reveal either.
    assert(hg_action(app,130,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,594,0,0,0,0,0,0,NULL,0));
    NSDictionary *icon = findPart(app,500,14);
    double right = [icon[@"x"] doubleValue] + 15, bottom = [icon[@"y"] doubleValue] + 14;
    dragDock(app,right,bottom,15,bottom);
    assert([findPart(app,500,14)[@"x"] doubleValue] < 60 && !(hg_query(app,84) & 1));
    assert(hg_action(app,506,14,1,0,0,0,0,NULL,0) && !(hg_query(app,84) & 1));
    assert(hg_action(app,594,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,109,1) && !findPart(app,109,14));
}

void test_shortcut_prompt_dock(uint64_t app) {
    // Split another tool into Shortcuts from the menu, then repeat with the rail drag handle.
    assert(hg_action(app,505,2,14,0,0,0,0,NULL,0));
    assert(hg_query(app,13) == 150 && findPart(app,109,2) && findPart(app,109,14));
    assert(hg_action(app,503,2,1,0,0,0,0,NULL,0));
    assert(hg_query(app,13) == 150 && !findPart(app,109,14));
    assert(hg_action(app,502,2,0,0,0,0,0,NULL,0));
    assert(hg_query(app,13) == 150 && findPart(app,109,14));
    assert(hg_action(app,506,2,0,0,0,0,0,NULL,0));
    NSDictionary *icon = findPart(app,500,2);
    NSDictionary *field = findPart(app,260,0);
    assert(icon && field);
    dragDock(app,[icon[@"x"] doubleValue] + 14,[icon[@"y"] doubleValue] + 14,
             [field[@"x"] doubleValue] + 20,[field[@"y"] doubleValue]);
    assert(hg_query(app,13) == 150 && findPart(app,109,2) && findPart(app,109,14));
    assert(hg_action(app,506,2,0,0,0,0,0,NULL,0));
    for (int i = 4; i >= 1; --i) assert(hg_action(app,507,2,i,0,0,0,0,NULL,0));
    assert(hg_query(app,13) == 150 && findPart(app,109,14));
}

static void shortcutPanelChecks(uint64_t app) {
    uint64_t first = hg_query(app,0), length = hg_query(app,1);
    assert(length && hg_action(app,130,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,13) && !hg_query(app,16) && !hg_shortcut_table(app));
    assert(!hg_action(app,269,8,32,0,0,0,0,NULL,0));
    assert(!hg_action(app,269,1,30,0,0,0,0,NULL,0));
    clickPart(app,260,0);
    assert(hg_action(app,23,0,0,0,0,0,0,NULL,0) && hg_query(app,13) == 260);
    assert(!hg_action(app,109,14,4,0,0,0,0,NULL,0) && hg_query(app,13) == 260);
    const char *missing = "no_such_command_9281";
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)missing,strlen(missing)));
    assert(!shortcutAction(app,2));
    assert(hg_action(app,35,1,0,0,0,0,0,(const uint8_t *)"\uF701",3) && hg_query(app,13) == 260);
    assert(hg_action(app,23,1,0,0,0,0,0,NULL,0) && hg_query(app,13) == 260);
    assert(hg_action(app,24,0,0,0,0,0,0,NULL,0) && hg_query(app,13) == 260);
    assert(hg_action(app,12,UINT64_MAX,0,0,0,0,0,NULL,0));
    clickControl(app,shortcutAction(app,0));
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"굵",3));
    assert(hg_action(app,17,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,17,1,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,13) && shortcutAction(app,0));
    assert(hg_query(app,0) == first && hg_query(app,1) == length);
    clickControl(app,shortcutAction(app,0));
    clickControl(app,shortcutAction(app,31));
    NSDictionary *bold = shortcutAction(app,2);
    assert([bold[@"label"] hasPrefix:@"굵게"] && [bold[@"h"] doubleValue] == 22);
    clickControl(app,bold);
    assert(!hg_query(app,16) && !hg_shortcut_table(app));
    NSDictionary *change = findPart(app,262,-1);
    clickControl(app,change);
    assert(hg_query(app,16) && !findPart(app,45,1));
    NSDictionary *cancel = findPart(app,132,0);
    assert(cancel && [cancel[@"x"] doubleValue] < [change[@"x"] doubleValue]);
    double x = [cancel[@"x"] doubleValue], y = [cancel[@"y"] doubleValue] - 85;
    assert(hg_action(app,20,1,0,0,0,x,y,NULL,0) && hg_action(app,22,0,0,0,0,x,y,NULL,0));
    assert(hg_query(app,16) && hg_query(app,0) == first && hg_query(app,1) == length);
    assert(hg_action(app,35,1,0,0,0,0,0,(const uint8_t *)"c",1));
    assert(![shortcutAction(app,12)[@"enabled"] boolValue]);
    clickControl(app,cancel);
    assert(!hg_query(app,16) && hg_query(app,0) == first && hg_query(app,1) == length);
    assert(hg_action(app,35,1,0,0,0,0,0,(const uint8_t *)"b",1));
    assert([findPart(app,45,1)[@"selected"] boolValue]);
    assert(hg_action(app,35,1,0,0,0,0,0,(const uint8_t *)"b",1));
    // A click where the now-hidden toolbar was must not change formatting.
    NSDictionary *hiddenBold = findPart(app,45,1);
    clickPart(app,260,0);
    assert(!findPart(app,45,1));
    clickControl(app,hiddenBold);
    assert(!hg_query(app,13) && hg_action(app,1,first,length,UINT64_MAX,0,0,0,NULL,0));
    assert(![findPart(app,45,1)[@"selected"] boolValue]);
    clickPart(app,260,0);
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"굵",3));
    clickControl(app,shortcutAction(app,31));
    clickControl(app,shortcutAction(app,0));
    clickPart(app,109,14);
    assert(!findPart(app,260,0) && !hg_query(app,13) && hg_query(app,0) == first && hg_query(app,1) == length);
}

void test_selection_toolbar(uint64_t app) {
    shortcutPanelChecks(app);
    NSDictionary *bold = findPart(app,45,1);
    assert(bold && ![bold[@"selected"] boolValue]);
    uint64_t first = hg_query(app,0), length = hg_query(app,1);
    clickPart(app,45,1);
    assert([findPart(app,45,1)[@"selected"] boolValue]);
    assert(hg_query(app,0) == first && hg_query(app,1) == length);
    clickPart(app,285,0);
    assert(findPart(app,41,0) && findPart(app,41,6) && ![findPart(app,41,11)[@"enabled"] boolValue]);
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,41,6) && findPart(app,45,1));
}

static void modalChecks(uint64_t app) {
    uint64_t doc = hg_query(app,9);
    assert(hg_action(app,113,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,284,-1) && !findPart(app,500,-1));
    assert([findPart(app,128,1)[@"label"] isEqualToString:@"설정…"]);
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"한",3));
    assert(hg_action(app,8,0,0,0,0,0,0,NULL,0) && hg_query(app,13) == 113);
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,113,0,0,0,0,0,0,NULL,0));
    clickPart(app,130,-1);
    assert(hg_query(app,16) && !hg_query(app,13));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,16) && hg_query(app,13) == 113);
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,130,0,0,0,0,0,0,NULL,0) && !hg_query(app,13));
    assert(findPart(app,500,-1) && !hg_shortcut_table(app));
    clickPart(app,260,0);
    assert(hg_query(app,13) == 260);
    assert(hg_action(app,23,1,0,0,0,0,0,NULL,0) && !hg_query(app,13));
    // Command-Down enters the same visible list as Down, including with a filter.
    clickPart(app,260,0);
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)"굵게",6));
    assert(hg_action(app,35,1,0,0,0,0,0,(const uint8_t *)"\uF701",3) && hg_shortcut_table(app));
    assert([shortcutAction(app,2)[@"label"] hasPrefix:@"굵게"]);
    clickControl(app,shortcutAction(app,0));
    assert(hg_query(app,13) == 260);
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"설",3));
    assert(hg_action(app,8,0,0,0,0,0,0,NULL,0) && hg_query(app,13) == 260);
    const char *search = "정";
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)search,strlen(search)));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0) && !hg_query(app,13));
    assert(findPart(app,260,0) && !hg_shortcut_table(app));
    assert([shortcutAction(app,2)[@"label"] containsString:@"설정"]);
    clickControl(app,shortcutAction(app,0));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0) && !hg_query(app,13));
    assert(hg_action(app,109,14,2,0,0,0,0,NULL,0) && !findPart(app,260,0));
    assert(hg_query(app,9) == doc && findPart(app,284,0));
    assert(hg_action(app,118,9,0,0,0,0,0,NULL,0));
    assert(![findPart(app,118,11)[@"enabled"] boolValue]);
    clickPart(app,118,12);
    assert(hg_query(app,13) == 193);
    clickPart(app,114,0);
    assert(!hg_query(app,13) && hg_query(app,9) == doc);
}

static void paneMenuChecks(uint64_t app) {
    uint64_t tab = hg_query(app,23), count = hg_query(app,24);
    assert(hg_action(app,106,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,611,0) && !findPart(app,120,0));
    assert(hg_action(app,23,1,0,0,0,0,0,NULL,0));
    assert([findPart(app,611,0)[@"selected"] boolValue]);
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,23) == tab && hg_query(app,24) == count);
    assert(!findPart(app,120,0) && !findPart(app,106,0));
    assert(hg_action(app,120,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,611,0));
    assert(hg_action(app,20,1,0,0,0,3,3,NULL,0));
    assert(!findPart(app,611,0) && hg_query(app,23) == tab);
    clickPart(app,119,0);
    assert(![findPart(app,611,0)[@"enabled"] boolValue]);
    assert(hg_action(app,23,1,0,0,0,0,0,NULL,0));
    assert([findPart(app,611,1)[@"selected"] boolValue]);
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    NSDictionary *activeTab = findPart(app,126,(NSInteger)tab);
    assert(activeTab);
    double x = [activeTab[@"x"] doubleValue] + 12;
    assert(hg_action(app,36,0,0,0,0,x,20,NULL,0));
    assert([findPart(app,611,0)[@"label"] containsString:@"닫기"]);
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,23) == tab && hg_query(app,24) == count);
}

static void entryActions(uint64_t app) {
    uint64_t doc = hg_query(app,9), tab = hg_query(app,23);
    assert(hg_action(app,631,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,12) == 631);
    assert(hg_action(app,34,0,0,0,0,0,0,NULL,0));
    assert(hg_action(app,116,0,0,0,0,0,0,NULL,0));
    assert(!findPart(app,128,0) && !findPart(app,114,0));
    assert(!hg_action(app,8,0,0,0,0,0,0,NULL,0) && hg_query(app,13) == 116);
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"테",3));
    assert(!hg_action(app,128,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,13) == 116);
    assert(hg_action(app,8,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,13) == 116 && !hg_query(app,3));
    assert(!findPart(app,128,0) && !findPart(app,114,0));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(!hg_query(app,13) && !findPart(app,111,-1));
    assert(hg_query(app,9) == doc && hg_query(app,23) == tab);
}

static uint64_t spaceTreeChecks(uint64_t app) {
    uint64_t document = hg_query(app, 9), tab = hg_query(app, 23);
    assert(document && findPart(app,100,document));
    assert(!hg_action(app,115,0,0,0,0,0,0,NULL,0));
    assert(!hg_action(app,115,0,1,0,0,0,0,NULL,0));
    assert(!hg_query(app,13) && hg_query(app,9) == document && hg_query(app,23) == tab);
    for (NSInteger op = 713; op <= 716; ++op) assert(!findPart(app,op,-1));
    clickPart(app,664,0);
    assert(!findPart(app,100,document) && hg_query(app,23) == tab);
    clickPart(app,664,0);
    assert(findPart(app,100,document) && !findPart(app,155,0));
    clickPart(app,116,0);
    assert(hg_query(app,13) == 116 && hg_query(app,9) == document);
    const char *name = "독서";
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)name,strlen(name)));
    assert(hg_action(app,8,0,0,0,0,0,0,NULL,0));
    NSInteger folder = [findPart(app,111,-1)[@"a"] integerValue];
    assert(folder > 0);
    assert(!findPart(app,595,0));
    assert(!hg_action(app,116,(uint64_t)folder,1,0,0,0,0,NULL,0) && !hg_query(app,13));
    clickPart(app,100,document);
    assert(![findPart(app,111,folder)[@"selected"] boolValue]);
    clickPart(app,115,folder);
    uint64_t created = hg_query(app,9);
    assert(created && created != document && !hg_query(app,13) && findPart(app,100,created));
    assert(hg_action(app,130,0,0,0,0,0,0,NULL,0));
    clickPart(app,111,folder);
    assert(hg_query(app,28));
    clickPart(app,260,0);
    clickControl(app,shortcutAction(app,31));
    assert(!hg_query(app,28) && !hg_query(app,13));
    clickPart(app,109,14);
    assert(!findPart(app,100,created) && findPart(app,100,document));
    clickPart(app,111,folder);
    clickPart(app,100,document);
    assert(hg_query(app,23) == tab && hg_query(app,9) == document && !hg_query(app,28));
    clickPart(app,100,created);
    assert(hg_query(app,9) == created && !hg_query(app,28));
    const char *body = "바로 쓰기";
    assert(hg_action(app,3,0,0,UINT64_MAX,0,0,0,(const uint8_t *)body,strlen(body)));
    uint8_t text[64];
    assert(hg_text(app,0,text,sizeof(text)) == strlen(body) && !memcmp(text,body,strlen(body)));
    assert(hg_action(app,101,0,0,0,0,0,0,NULL,0));
    assert(hg_query(app,23) == tab && findPart(app,100,created));
    clickPart(app,500,1);
    assert(!findPart(app,664,0) && !findPart(app,100,document));
    clickPart(app,500,1);
    clickPart(app,500,3);
    assert(hg_query(app,13) == 112);
    if (findPart(app,519,0)) clickPart(app,519,0);
    assert(findPart(app,509,tab));
    clickPart(app,515,0);
    assert(!findPart(app,509,tab));
    clickPart(app,515,0);
    clickPart(app,509,tab);
    assert(!hg_query(app,13) && hg_query(app,23) == tab && hg_query(app,9) == document);
    clickPart(app,109,3);
    assert(findPart(app,100,document) && hg_query(app,9) == document);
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
    NSDictionary *tab = findPart(app,126,(NSInteger)hg_query(app,23));
    assert(tab && hg_title_drag(app, 89, 20) && !hg_title_drag(app, [tab[@"x"] doubleValue] + 12, 20));
    assert(!hg_title_drag(app, 89, 40));
    assert(!focused(app) && command(app,1));
    assert([focused(app)[@"group"] unsignedLongLongValue] == 1);
    assert(command(app,6));
    assert([focused(app)[@"op"] unsignedLongLongValue] == 284);
    assert(command(app,1));
    assert([focused(app)[@"group"] unsignedLongLongValue] == 2);
    assert(command(app,2) && command(app,7) && findPart(app,284,2));
    assert(!focused(app));
    clickPart(app,284,2);
    assert(findPart(app,118,20) && findPart(app,118,21) && findPart(app,118,22));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    // Escape returns from the appearance submenu before closing the account menu.
    assert(findPart(app,284,2) && !findPart(app,284,0));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    assert(findPart(app,284,0));
    NSArray *items = parts(app);
    NSUInteger i = 0;
    for (NSDictionary *p in items) {
        if ([p[@"op"] integerValue] != 284) { ++i; continue; }
        NSData *name = [p[@"label"] dataUsingEncoding:NSUTF8StringEncoding];
        assert(!hg_action(app,661,i,284,0,0,0,0,(const uint8_t *)"old",3));
        assert(hg_action(app,661,i,284,0,0,0,0,name.bytes,name.length));
        assert(findPart(app,284,2));
        assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
        break;
    }
    assert(i < items.count);
    assert(hg_action(app,2,1,0,UINT64_MAX,0,0,0,(const uint8_t *)"ㅎ",3));
    // A leftover move from a canceled handle must not commit the composition.
    assert(!hg_action(app,21,0,0,0,0,230,150,NULL,0));
    assert(hg_query(app,2) != UINT64_MAX && hg_query(app,3) == 1);
    assert(!command(app,1) && !hg_query(app,73));
    assert(hg_action(app,5,0,0,0,0,0,0,NULL,0));
    return collection;
}
