#import <Foundation/Foundation.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import <assert.h>

// Windows share document bodies, saves and undo. Each window keeps its own
// organization, tabs and selection, and new windows start in their source's.
// An account without a confirmed organization asks for one once at start.
extern NSArray<NSNumber *> *test_organizations(void);
extern NSDictionary *test_window(uint64_t app);
extern bool test_restart(uint64_t saved);

#define CHECK(expr) assert((expr) && !blood_last_trap_code())
#define SEND(op,a,b,str) CHECK(hg_action(app,op,a,b,UINT64_MAX,0,0,0,(const uint8_t *)(str),strlen(str)))
#define KEY(op,a) SEND(op,a,0,"")
#define INPUT(text) SEND(HGInsert,0,0,text)
#define GET(id) hg_query(app,id)
#define REFUSED(op,a,b) CHECK(!hg_action(app,op,a,b,UINT64_MAX,0,0,0,NULL,0))

static NSData *readText(uint64_t app, HGTextKey key) {
    uint8_t probe[1];
    uint64_t size = hg_text(app,key,probe,sizeof(probe));
    CHECK(size < (1 << 22));
    NSMutableData *data = [NSMutableData dataWithLength:size + 1];
    CHECK(hg_text(app,key,data.mutableBytes,data.length) == size);
    data.length = size;
    return data;
}

static NSString *body(uint64_t app) {
    return [[NSString alloc] initWithData:readText(app,HGTextBody) encoding:NSUTF8StringEncoding];
}

static NSDictionary *part(uint64_t app, HGAction op, uint64_t a, NSString *label) {
    NSArray *list = [NSJSONSerialization JSONObjectWithData:readText(app,HGTextControls) options:0 error:nil];
    CHECK([list isKindOfClass:NSArray.class]);
    for (NSDictionary *item in list) {
        if ([item[@"op"] unsignedLongLongValue] != op) continue;
        if (label ? [item[@"label"] isEqualToString:label] : [item[@"a"] unsignedLongLongValue] == a) return item;
    }
    return nil;
}

// The picker draws a disabled heading, then one op 611 row per choice in the
// window's choice order. A row part carries only its index, so map by position.
static NSDictionary *menuRow(uint64_t app, uint64_t id) {
    NSArray *choices = test_window(app)[@"choices"];
    for (NSUInteger i = 0; i < choices.count; ++i) {
        if ([choices[i][@"id"] unsignedLongLongValue] == id) return part(app,HGPaneItem,i + 1,nil);
    }
    return nil;
}

static BOOL menuOpen(uint64_t app) { return part(app,HGPaneItem,0,nil) != nil; }

// A failed click names its line, part, phase and the window's message.
static void clickAt(uint64_t app, NSDictionary *p, int line) {
    if (!p || ![p[@"enabled"] boolValue]) fprintf(stderr, "OrganizationDriver.m:%d: no enabled part %s\n", line, p ? p.description.UTF8String : "nil");
    CHECK(p && [p[@"enabled"] boolValue]);
    double x = [p[@"x"] doubleValue] + [p[@"w"] doubleValue] * 0.5;
    double y = [p[@"y"] doubleValue] + [p[@"h"] doubleValue] * 0.5;
    const char *phase = "press";
    bool ok = hg_action(app,HGMouseDown,1,0,0,0,x,y,NULL,0) && !blood_last_trap_code();
    if (ok) {
        phase = "release";
        ok = hg_action(app,HGMouseUp,0,0,0,0,x,y,NULL,0) && !blood_last_trap_code();
    }
    if (!ok) {
        int32_t trap = blood_last_trap_code();
        uint8_t message[1024];
        uint64_t n = trap ? 0 : hg_text(app,HGTextMessage,message,sizeof(message));
        fprintf(stderr, "OrganizationDriver.m:%d: %s of op %lld \"%s\" failed, trap %d %s, message \"%.*s\"\n", line, phase,
                [p[@"op"] longLongValue], [(p[@"label"] ?: @"") UTF8String], trap, trap && blood_last_trap_msg() ? blood_last_trap_msg() : "",
                (int)(n < sizeof(message) ? n : 0), (const char *)message);
    }
    CHECK(ok);
}
#define click(app,p) clickAt(app,p,__LINE__)

static uint64_t organization(uint64_t app) { return [test_window(app)[@"organization"] unsignedLongLongValue]; }

static BOOL lists(uint64_t app, uint64_t document) {
    return [test_window(app)[@"documents"] containsObject:@(document)];
}

// The regular timer delivers a switch that waits for the panel worker.
static void settle(uint64_t app, uint64_t target) {
    for (int i = 0; i < 300 && (GET(HGPanelOwner) != UINT64_MAX || organization(app) != target); ++i) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        (void)hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0);
    }
    CHECK(GET(HGPanelOwner) == UINT64_MAX && organization(app) == target && GET(HGReady));
}

static void tabPoint(uint64_t app, uint64_t tab, double point[2]) {
    double bounds[8];
    CHECK(hg_tab_bounds(app,tab,bounds,8) && hg_tab_strip(app,bounds[2],bounds[3]));
    point[0] = bounds[2];
    point[1] = bounds[3];
}

// Moved from WorkspaceDriver: a copied tab edits the same document in a second
// window, and tabs move between windows of the same workspace.
void test_window_events(uint64_t app) {
    uint64_t original = GET(HGDocument), tab = GET(HGCurrentTab), count = GET(HGTabCount);
    double home[2];
    tabPoint(app,tab,home);
    KEY(HGMove,HGMoveDocumentEnd);
    SEND(HGMark,1,0,"ㅎ");
    KEY(HGDuplicateWindow,HGNoArgument);
    uint64_t child = GET(HGWindowTarget);
    CHECK(child && child != UINT64_MAX && GET(HGMarkedStart) == UINT64_MAX);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_use_window(app,child));
    CHECK(GET(HGDocument) == original && GET(HGCurrentTab) != tab && GET(HGTabCount) == 1);
    uint64_t other = GET(HGCurrentTab);
    INPUT("창 간 편집");
    CHECK(hg_use_window(app,0) && GET(HGCurrentTab) == tab);
    CHECK([body(app) hasSuffix:@"창 간 편집"]);
    KEY(HGUndo,HGNoArgument);
    CHECK(hg_use_window(app,child) && ![body(app) hasSuffix:@"창 간 편집"]);
    KEY(HGRedo,HGNoArgument);
    CHECK([body(app) hasSuffix:@"창 간 편집"]);
    KEY(HGSave,HGNoArgument);
    CHECK(!hg_drop_tab(app,other,UINT64_MAX,450,200));
    CHECK(GET(HGTabCount) == 1 && GET(HGWindowID) == child);
    CHECK(!hg_drop_tab(app,other,0,450,200));
    CHECK(GET(HGTabCount) == 1 && GET(HGWindowID) == child && GET(HGCurrentTab) == other);
    CHECK(hg_drop_tab(app,other,0,home[0],home[1]));
    CHECK(GET(HGTabCount) == 0 && GET(HGWindowTarget) == 0);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_close_window(app,child));
    CHECK(GET(HGWindowID) == 0 && GET(HGTabCount) == count + 1 && GET(HGCurrentTab) == other);
    CHECK(!hg_use_window(app,child));
    KEY(HGDetachTab,HGNoArgument);
    uint64_t detached = GET(HGWindowTarget);
    CHECK(detached && detached != UINT64_MAX);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_use_window(app,detached) && GET(HGCurrentTab) == other);
    KEY(HGDetachTab,HGNoArgument);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_close_window(app,detached));
    CHECK(GET(HGCurrentTab) == other && GET(HGTabCount) == count + 1);
    KEY(HGCloseTab,other);
    CHECK(GET(HGTabCount) == count);
    KEY(HGReopenTab,HGNoArgument);
    CHECK(GET(HGTabCount) == count + 1 && GET(HGCurrentTab) == other && GET(HGDocument) == original);
    KEY(HGCloseTab,other);
    CHECK(GET(HGTabCount) == count);
    KEY(HGOpenDocument,original);
    KEY(HGSave,HGNoArgument);
}

static void checkChoices(uint64_t app, NSArray<NSNumber *> *ids) {
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    for (NSDictionary *choice in test_window(app)[@"choices"]) found[choice[@"id"]] = choice;
    CHECK(found.count == 3);
    NSArray *roles = @[@"admin", @"member", @"guest"], *counts = @[@1, @1, @0];
    for (NSUInteger i = 0; i < 3; ++i) {
        NSDictionary *choice = found[ids[i]];
        CHECK([choice[@"role"] isEqual:roles[i]] && [choice[@"count"] isEqual:counts[i]]);
        CHECK([choice[@"personal"] boolValue] == (i == 0));
    }
}

// Each row reads its name, then its role. Only the window's own organization
// starts highlighted, and nothing follows the last choice.
static void checkMenu(uint64_t app, NSArray<NSNumber *> *ids) {
    NSDictionary *heading = part(app,HGPaneItem,0,nil);
    CHECK(heading && [heading[@"label"] isEqualToString:@"이 창의 조직"] && ![heading[@"enabled"] boolValue]);
    NSArray *names = @[@"개인, ", @"기획, ", @"외부, "], *roles = @[@"내 계정", @"멤버", @"게스트"];
    for (NSUInteger i = 0; i < 3; ++i) {
        uint64_t id = ids[i].unsignedLongLongValue;
        NSDictionary *row = menuRow(app,id);
        CHECK(row && [row[@"enabled"] boolValue] && [row[@"label"] hasPrefix:names[i]]);
        CHECK([row[@"label"] containsString:roles[i]]);
        CHECK([row[@"selected"] boolValue] == (id == organization(app)));
    }
    CHECK(!part(app,HGPaneItem,4,nil));
}

static uint64_t number(uint64_t app, NSString *key) { return [test_window(app)[key] unsignedLongLongValue]; }

// The service restores the organization as start_library does, then the window
// starts again the way the host starts it (op 32).
static void relaunch(uint64_t app, uint64_t saved) {
    CHECK(test_restart(saved));
    KEY(HGStart,HGNoArgument);
    CHECK(GET(HGReady) && GET(HGPanelOwner) == UINT64_MAX);
}

// Without a confirmed choice the window keeps every choice and shows no
// workspace, tree or document. Only then does the menu open by itself.
static void checkUnchosen(uint64_t app, NSArray<NSNumber *> *ids) {
    CHECK(!organization(app) && !number(app,@"space") && !number(app,@"tree") && !GET(HGDocument) && !GET(HGWritable));
    checkChoices(app,ids);
    CHECK(menuOpen(app));
    checkMenu(app,ids);
}

// A new account chooses its first organization through the button and a menu row.
static void testFirstChoice(uint64_t app, NSArray<NSNumber *> *ids, uint64_t collection, uint64_t shared) {
    uint64_t personal = ids[0].unsignedLongLongValue;
    relaunch(app,1);
    checkUnchosen(app,ids);
    KEY(HGCancel,HGNoArgument);
    CHECK(!menuOpen(app) && !organization(app));
    REFUSED(HGOpenDocument,shared,0);
    REFUSED(HGNewDocument,collection,HGCreateNumbered);
    // Esc confirmed nothing, so the next restore finds no choice either. The
    // regular timer reloads that list and the menu stays closed.
    CHECK(test_restart(0));
    for (int i = 0; i < 20; ++i) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        (void)hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0);
        CHECK(!menuOpen(app) && !organization(app) && !number(app,@"tree") && !GET(HGDocument));
    }
    click(app,part(app,HGOrganizationMenu,0,nil));
    checkMenu(app,ids);
    click(app,menuRow(app,personal));
    settle(app,personal);
    uint64_t space = number(app,@"space"), shown = GET(HGDocument);
    CHECK(space && shown && lists(app,shown) && lists(app,shared) && GET(HGWritable) && !menuOpen(app));
    // Op 754 remembered the choice: the next start opens it without the menu.
    relaunch(app,0);
    CHECK(organization(app) == personal && number(app,@"space") == space && lists(app,shared) && !menuOpen(app));
    // A remembered organization the account has left asks once more.
    relaunch(app,2);
    checkUnchosen(app,ids);
    click(app,menuRow(app,personal));
    settle(app,personal);
    CHECK(number(app,@"space") == space && lists(app,shared) && !menuOpen(app));
}

// The fixture has no server, so switches use the cached copies as offline.
void test_window_organizations(uint64_t app, uint64_t collection) {
    SEND(HGNewDocument,collection,HGCreateNumbered,"");
    uint64_t shared = GET(HGDocument);
    INPUT("개인 공통 문구");
    KEY(HGSave,HGNoArgument);
    NSArray<NSNumber *> *ids = test_organizations();
    uint64_t personal = ids[0].unsignedLongLongValue, plan = ids[1].unsignedLongLongValue;
    uint64_t guest = ids[2].unsignedLongLongValue, planned = ids[3].unsignedLongLongValue;
    settle(app,personal);
    CHECK(GET(HGDocument) == shared && lists(app,shared) && !lists(app,planned));
    checkChoices(app,ids);
    KEY(HGDuplicateWindow,HGNoArgument);
    uint64_t child = GET(HGWindowTarget);
    CHECK(child && child != UINT64_MAX);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_use_window(app,child) && organization(app) == personal && GET(HGDocument) == shared && GET(HGTabCount) == 1);
    uint64_t childTab = GET(HGCurrentTab);
    CHECK(hg_use_window(app,0) && GET(HGDocument) == shared);
    uint64_t tab = GET(HGCurrentTab), tabs = GET(HGTabCount);
    SEND(HGSelect,2,0,"");
    // The picker lists every organization. Toggling, Esc and the checked row
    // close it without a switch, keeping the tab and caret.
    click(app,part(app,HGOrganizationMenu,0,nil));
    checkMenu(app,ids);
    KEY(HGOrganizationMenu,HGNoArgument);
    CHECK(!menuOpen(app) && organization(app) == personal && GET(HGCurrentTab) == tab && GET(HGSelectionStart) == 2);
    click(app,part(app,HGOrganizationMenu,0,nil));
    CHECK(menuOpen(app));
    KEY(HGCancel,HGNoArgument);
    CHECK(!menuOpen(app) && organization(app) == personal && GET(HGCurrentTab) == tab && GET(HGSelectionStart) == 2);
    click(app,part(app,HGOrganizationMenu,0,nil));
    click(app,menuRow(app,personal));
    CHECK(!menuOpen(app) && organization(app) == personal && GET(HGCurrentTab) == tab && GET(HGSelectionStart) == 2);
    CHECK(GET(HGPanelOwner) == UINT64_MAX);
    // An identifier outside the choices fails and keeps the window as it was.
    REFUSED(HGChooseOrganization,planned,0);
    CHECK(organization(app) == personal && GET(HGCurrentTab) == tab && GET(HGDocument) == shared && GET(HGPanelOwner) == UINT64_MAX);
    // Only the main window moves. Its tabs, explorer, search and creation follow.
    click(app,part(app,HGOrganizationMenu,0,nil));
    click(app,menuRow(app,plan));
    settle(app,plan);
    CHECK([test_window(app)[@"space"] unsignedLongLongValue] && GET(HGDocument) == planned);
    CHECK([body(app) isEqualToString:@"기획 공통 문구"] && lists(app,planned) && !lists(app,shared));
    uint64_t planTab = GET(HGCurrentTab), planTabs = GET(HGTabCount);
    CHECK(planTab != tab && planTab != childTab);
    REFUSED(HGOpenDocument,shared,0);
    REFUSED(HGNewDocument,collection,HGCreateNumbered);
    KEY(HGSearch,HGNoArgument);
    INPUT("공통 문구");
    for (int i = 0; i < 300 && !GET(HGFindResultCount); ++i) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        (void)hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0);
    }
    CHECK(GET(HGFindResultCount) == 1);
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGField) && GET(HGDocument) == planned && GET(HGCurrentTab) == planTab && GET(HGTabCount) == planTabs);
    double mainPoint[2], childPoint[2];
    tabPoint(app,planTab,mainPoint);
    // The secondary window still edits and creates in the personal organization.
    CHECK(hg_use_window(app,child) && organization(app) == personal && GET(HGCurrentTab) == childTab);
    CHECK(GET(HGDocument) == shared && lists(app,shared) && !lists(app,planned));
    tabPoint(app,childTab,childPoint);
    CHECK(!hg_drop_tab(app,childTab,0,mainPoint[0],mainPoint[1]));
    CHECK(GET(HGWindowID) == child && GET(HGCurrentTab) == childTab && GET(HGTabCount) == 1);
    KEY(HGMove,HGMoveDocumentEnd);
    INPUT(" 보조 편집");
    SEND(HGNewDocument,collection,HGCreateNumbered,"");
    uint64_t created = GET(HGDocument);
    CHECK(created != shared && created != planned && GET(HGTabCount) == 2 && lists(app,created));
    KEY(HGCloseTab,HGNoArgument);
    CHECK(GET(HGDocument) == shared && GET(HGCurrentTab) == childTab);
    KEY(HGSave,HGNoArgument);
    CHECK(!GET(HGDirty));
    CHECK(hg_use_window(app,0) && organization(app) == plan && GET(HGCurrentTab) == planTab && GET(HGDocument) == planned);
    CHECK(!hg_drop_tab(app,planTab,child,childPoint[0],childPoint[1]));
    CHECK(GET(HGWindowID) == 0 && GET(HGCurrentTab) == planTab && GET(HGTabCount) == planTabs);
    // A new window starts in its source's organization and never switches alone.
    KEY(HGDuplicateWindow,HGNoArgument);
    uint64_t copy = GET(HGWindowTarget);
    CHECK(copy && copy != UINT64_MAX && copy != child);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_use_window(app,copy) && organization(app) == plan && GET(HGDocument) == planned);
    CHECK(hg_close_window(app,copy) && GET(HGWindowID) == 0 && organization(app) == plan);
    // An empty guest organization offers no space, document or creation target.
    // The regular state poll keeps it usable without a bound workspace.
    KEY(HGChooseOrganization,guest);
    settle(app,guest);
    (void)hg_action(app,HGPoll,0,0,0,0,0,0,NULL,0);
    NSDictionary *empty = test_window(app);
    CHECK(GET(HGReady) && [empty[@"organization"] unsignedLongLongValue] == guest);
    CHECK(GET(HGKeepsEmptyWindow) && !GET(HGShortcutFocus));
    CHECK(![empty[@"space"] unsignedLongLongValue] && ![empty[@"documents"] count] && !GET(HGDocument));
    REFUSED(HGNewDocument,collection,HGCreateNumbered);
    // Back home by a real click from the empty organization, which is checked.
    // Layout and caret return with the other window's edit and undo.
    click(app,part(app,HGOrganizationMenu,0,nil));
    checkMenu(app,ids);
    click(app,menuRow(app,personal));
    settle(app,personal);
    CHECK(GET(HGCurrentTab) == tab && GET(HGTabCount) == tabs && GET(HGDocument) == shared && GET(HGSelectionStart) == 2);
    CHECK([body(app) hasSuffix:@" 보조 편집"]);
    KEY(HGUndo,HGNoArgument);
    CHECK(![body(app) hasSuffix:@" 보조 편집"]);
    KEY(HGRedo,HGNoArgument);
    CHECK([body(app) hasSuffix:@" 보조 편집"]);
    KEY(HGSave,HGNoArgument);
    // In the same organization again, the secondary tab merges back.
    tabPoint(app,tab,mainPoint);
    CHECK(hg_use_window(app,child) && organization(app) == personal);
    CHECK(hg_drop_tab(app,childTab,0,mainPoint[0],mainPoint[1]));
    CHECK(GET(HGTabCount) == 0 && GET(HGWindowTarget) == 0);
    KEY(HGCancelDrag,HGNoArgument);
    CHECK(hg_close_window(app,child));
    CHECK(GET(HGWindowID) == 0 && GET(HGTabCount) == tabs + 1 && organization(app) == personal);
    testFirstChoice(app,ids,collection,shared);
}
