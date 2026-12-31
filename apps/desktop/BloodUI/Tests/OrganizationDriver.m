#import <Foundation/Foundation.h>
#import "outline.h"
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
#define INPUT(text) SEND(3,0,0,text)
#define GET(id) hg_query(app,id)
#define REFUSED(op,a,b) CHECK(!hg_action(app,op,a,b,UINT64_MAX,0,0,0,NULL,0))

static NSData *readText(uint64_t app, uint64_t key) {
    uint8_t probe[1];
    uint64_t size = hg_text(app,key,probe,sizeof(probe));
    CHECK(size < (1 << 22));
    NSMutableData *data = [NSMutableData dataWithLength:size + 1];
    CHECK(hg_text(app,key,data.mutableBytes,data.length) == size);
    data.length = size;
    return data;
}

static NSString *body(uint64_t app) {
    return [[NSString alloc] initWithData:readText(app,0) encoding:NSUTF8StringEncoding];
}

static NSDictionary *part(uint64_t app, NSInteger op, uint64_t a, NSString *label) {
    NSArray *list = [NSJSONSerialization JSONObjectWithData:readText(app,71) options:0 error:nil];
    CHECK([list isKindOfClass:NSArray.class]);
    for (NSDictionary *item in list) {
        if ([item[@"op"] integerValue] != op) continue;
        if (label ? [item[@"label"] isEqualToString:label] : [item[@"a"] unsignedLongLongValue] == a) return item;
    }
    return nil;
}

// The picker draws a disabled heading, then one op 611 row per choice in the
// window's choice order. A row part carries only its index, so map by position.
static NSDictionary *menuRow(uint64_t app, uint64_t id) {
    NSArray *choices = test_window(app)[@"choices"];
    for (NSUInteger i = 0; i < choices.count; ++i) {
        if ([choices[i][@"id"] unsignedLongLongValue] == id) return part(app,611,i + 1,nil);
    }
    return nil;
}

static BOOL menuOpen(uint64_t app) { return part(app,611,0,nil) != nil; }

// A failed click names its line, part, phase and the window's message.
static void clickAt(uint64_t app, NSDictionary *p, int line) {
    if (!p || ![p[@"enabled"] boolValue]) fprintf(stderr, "OrganizationDriver.m:%d: no enabled part %s\n", line, p ? p.description.UTF8String : "nil");
    CHECK(p && [p[@"enabled"] boolValue]);
    double x = [p[@"x"] doubleValue] + [p[@"w"] doubleValue] * 0.5;
    double y = [p[@"y"] doubleValue] + [p[@"h"] doubleValue] * 0.5;
    const char *phase = "press";
    bool ok = hg_action(app,20,1,0,0,0,x,y,NULL,0) && !blood_last_trap_code();
    if (ok) {
        phase = "release";
        ok = hg_action(app,22,0,0,0,0,x,y,NULL,0) && !blood_last_trap_code();
    }
    if (!ok) {
        int32_t trap = blood_last_trap_code();
        uint8_t message[1024];
        uint64_t n = trap ? 0 : hg_text(app,4,message,sizeof(message));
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
    for (int i = 0; i < 300 && (GET(27) != UINT64_MAX || organization(app) != target); ++i) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        (void)hg_action(app,30,0,0,0,0,0,0,NULL,0);
    }
    CHECK(GET(27) == UINT64_MAX && organization(app) == target && GET(10));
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
    uint64_t original = GET(9), tab = GET(23), count = GET(24);
    double home[2];
    tabPoint(app,tab,home);
    KEY(14,3);
    SEND(2,1,0,"ㅎ");
    KEY(271,0);
    uint64_t child = GET(22);
    CHECK(child && child != UINT64_MAX && GET(2) == UINT64_MAX);
    KEY(38,0);
    CHECK(hg_use_window(app,child));
    CHECK(GET(9) == original && GET(23) != tab && GET(24) == 1);
    uint64_t other = GET(23);
    INPUT("창 간 편집");
    CHECK(hg_use_window(app,0) && GET(23) == tab);
    CHECK([body(app) hasSuffix:@"창 간 편집"]);
    KEY(6,0);
    CHECK(hg_use_window(app,child) && ![body(app) hasSuffix:@"창 간 편집"]);
    KEY(7,0);
    CHECK([body(app) hasSuffix:@"창 간 편집"]);
    KEY(140,0);
    CHECK(!hg_drop_tab(app,other,UINT64_MAX,450,200));
    CHECK(GET(24) == 1 && GET(21) == child);
    CHECK(!hg_drop_tab(app,other,0,450,200));
    CHECK(GET(24) == 1 && GET(21) == child && GET(23) == other);
    CHECK(hg_drop_tab(app,other,0,home[0],home[1]));
    CHECK(GET(24) == 0 && GET(22) == 0);
    KEY(38,0);
    CHECK(hg_close_window(app,child));
    CHECK(GET(21) == 0 && GET(24) == count + 1 && GET(23) == other);
    CHECK(!hg_use_window(app,child));
    KEY(270,0);
    uint64_t detached = GET(22);
    CHECK(detached && detached != UINT64_MAX);
    KEY(38,0);
    CHECK(hg_use_window(app,detached) && GET(23) == other);
    KEY(270,0);
    KEY(38,0);
    CHECK(hg_close_window(app,detached));
    CHECK(GET(23) == other && GET(24) == count + 1);
    KEY(101,other);
    CHECK(GET(24) == count);
    KEY(272,0);
    CHECK(GET(24) == count + 1 && GET(23) == other && GET(9) == original);
    KEY(101,other);
    CHECK(GET(24) == count);
    KEY(100,original);
    KEY(140,0);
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
    NSDictionary *heading = part(app,611,0,nil);
    CHECK(heading && [heading[@"label"] isEqualToString:@"이 창의 조직"] && ![heading[@"enabled"] boolValue]);
    NSArray *names = @[@"개인, ", @"기획, ", @"외부, "], *roles = @[@"내 계정", @"멤버", @"게스트"];
    for (NSUInteger i = 0; i < 3; ++i) {
        uint64_t id = ids[i].unsignedLongLongValue;
        NSDictionary *row = menuRow(app,id);
        CHECK(row && [row[@"enabled"] boolValue] && [row[@"label"] hasPrefix:names[i]]);
        CHECK([row[@"label"] containsString:roles[i]]);
        CHECK([row[@"selected"] boolValue] == (id == organization(app)));
    }
    CHECK(!part(app,611,4,nil));
}

static uint64_t number(uint64_t app, NSString *key) { return [test_window(app)[key] unsignedLongLongValue]; }

// The service restores the organization as start_library does, then the window
// starts again the way the host starts it (op 32).
static void relaunch(uint64_t app, uint64_t saved) {
    CHECK(test_restart(saved));
    KEY(32,0);
    CHECK(GET(10) && GET(27) == UINT64_MAX);
}

// Without a confirmed choice the window keeps every choice and shows no
// workspace, tree or document. Only then does the menu open by itself.
static void checkUnchosen(uint64_t app, NSArray<NSNumber *> *ids) {
    CHECK(!organization(app) && !number(app,@"space") && !number(app,@"tree") && !GET(9) && !GET(14));
    checkChoices(app,ids);
    CHECK(menuOpen(app));
    checkMenu(app,ids);
}

// A new account chooses its first organization through the button and a menu row.
static void testFirstChoice(uint64_t app, NSArray<NSNumber *> *ids, uint64_t collection, uint64_t shared) {
    uint64_t personal = ids[0].unsignedLongLongValue;
    relaunch(app,1);
    checkUnchosen(app,ids);
    KEY(5,0);
    CHECK(!menuOpen(app) && !organization(app));
    REFUSED(100,shared,0);
    REFUSED(115,collection,1);
    // Esc confirmed nothing, so the next restore finds no choice either. The
    // regular timer reloads that list and the menu stays closed.
    CHECK(test_restart(0));
    for (int i = 0; i < 20; ++i) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        (void)hg_action(app,30,0,0,0,0,0,0,NULL,0);
        CHECK(!menuOpen(app) && !organization(app) && !number(app,@"tree") && !GET(9));
    }
    click(app,part(app,750,0,nil));
    checkMenu(app,ids);
    click(app,menuRow(app,personal));
    settle(app,personal);
    uint64_t space = number(app,@"space"), shown = GET(9);
    CHECK(space && shown && lists(app,shown) && lists(app,shared) && GET(14) && !menuOpen(app));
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
    SEND(115,collection,1,"");
    uint64_t shared = GET(9);
    INPUT("개인 공통 문구");
    KEY(140,0);
    NSArray<NSNumber *> *ids = test_organizations();
    uint64_t personal = ids[0].unsignedLongLongValue, plan = ids[1].unsignedLongLongValue;
    uint64_t guest = ids[2].unsignedLongLongValue, planned = ids[3].unsignedLongLongValue;
    settle(app,personal);
    CHECK(GET(9) == shared && lists(app,shared) && !lists(app,planned));
    checkChoices(app,ids);
    KEY(271,0);
    uint64_t child = GET(22);
    CHECK(child && child != UINT64_MAX);
    KEY(38,0);
    CHECK(hg_use_window(app,child) && organization(app) == personal && GET(9) == shared && GET(24) == 1);
    uint64_t childTab = GET(23);
    CHECK(hg_use_window(app,0) && GET(9) == shared);
    uint64_t tab = GET(23), tabs = GET(24);
    SEND(1,2,0,"");
    // The picker lists every organization. Toggling, Esc and the checked row
    // close it without a switch, keeping the tab and caret.
    click(app,part(app,750,0,nil));
    checkMenu(app,ids);
    KEY(750,0);
    CHECK(!menuOpen(app) && organization(app) == personal && GET(23) == tab && GET(0) == 2);
    click(app,part(app,750,0,nil));
    CHECK(menuOpen(app));
    KEY(5,0);
    CHECK(!menuOpen(app) && organization(app) == personal && GET(23) == tab && GET(0) == 2);
    click(app,part(app,750,0,nil));
    click(app,menuRow(app,personal));
    CHECK(!menuOpen(app) && organization(app) == personal && GET(23) == tab && GET(0) == 2);
    CHECK(GET(27) == UINT64_MAX);
    // An identifier outside the choices fails and keeps the window as it was.
    REFUSED(751,planned,0);
    CHECK(organization(app) == personal && GET(23) == tab && GET(9) == shared && GET(27) == UINT64_MAX);
    // Only the main window moves. Its tabs, explorer, search and creation follow.
    click(app,part(app,750,0,nil));
    click(app,menuRow(app,plan));
    settle(app,plan);
    CHECK([test_window(app)[@"space"] unsignedLongLongValue] && GET(9) == planned);
    CHECK([body(app) isEqualToString:@"기획 공통 문구"] && lists(app,planned) && !lists(app,shared));
    uint64_t planTab = GET(23), planTabs = GET(24);
    CHECK(planTab != tab && planTab != childTab);
    REFUSED(100,shared,0);
    REFUSED(115,collection,1);
    KEY(112,0);
    INPUT("공통 문구");
    for (int i = 0; i < 300 && !GET(86); ++i) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        (void)hg_action(app,30,0,0,0,0,0,0,NULL,0);
    }
    CHECK(GET(86) == 1);
    KEY(5,0);
    CHECK(!GET(13) && GET(9) == planned && GET(23) == planTab && GET(24) == planTabs);
    double mainPoint[2], childPoint[2];
    tabPoint(app,planTab,mainPoint);
    // The secondary window still edits and creates in the personal organization.
    CHECK(hg_use_window(app,child) && organization(app) == personal && GET(23) == childTab);
    CHECK(GET(9) == shared && lists(app,shared) && !lists(app,planned));
    tabPoint(app,childTab,childPoint);
    CHECK(!hg_drop_tab(app,childTab,0,mainPoint[0],mainPoint[1]));
    CHECK(GET(21) == child && GET(23) == childTab && GET(24) == 1);
    KEY(14,3);
    INPUT(" 보조 편집");
    SEND(115,collection,1,"");
    uint64_t created = GET(9);
    CHECK(created != shared && created != planned && GET(24) == 2 && lists(app,created));
    KEY(101,0);
    CHECK(GET(9) == shared && GET(23) == childTab);
    KEY(140,0);
    CHECK(!GET(11));
    CHECK(hg_use_window(app,0) && organization(app) == plan && GET(23) == planTab && GET(9) == planned);
    CHECK(!hg_drop_tab(app,planTab,child,childPoint[0],childPoint[1]));
    CHECK(GET(21) == 0 && GET(23) == planTab && GET(24) == planTabs);
    // A new window starts in its source's organization and never switches alone.
    KEY(271,0);
    uint64_t copy = GET(22);
    CHECK(copy && copy != UINT64_MAX && copy != child);
    KEY(38,0);
    CHECK(hg_use_window(app,copy) && organization(app) == plan && GET(9) == planned);
    CHECK(hg_close_window(app,copy) && GET(21) == 0 && organization(app) == plan);
    // An empty guest organization offers no space, document or creation target.
    // The regular state poll keeps it usable without a bound workspace.
    KEY(751,guest);
    settle(app,guest);
    (void)hg_action(app,30,0,0,0,0,0,0,NULL,0);
    NSDictionary *empty = test_window(app);
    CHECK(GET(10) && [empty[@"organization"] unsignedLongLongValue] == guest);
    CHECK(![empty[@"space"] unsignedLongLongValue] && ![empty[@"documents"] count] && !GET(9));
    REFUSED(115,collection,1);
    // Back home by a real click from the empty organization, which is checked.
    // Layout and caret return with the other window's edit and undo.
    click(app,part(app,750,0,nil));
    checkMenu(app,ids);
    click(app,menuRow(app,personal));
    settle(app,personal);
    CHECK(GET(23) == tab && GET(24) == tabs && GET(9) == shared && GET(0) == 2);
    CHECK([body(app) hasSuffix:@" 보조 편집"]);
    KEY(6,0);
    CHECK(![body(app) hasSuffix:@" 보조 편집"]);
    KEY(7,0);
    CHECK([body(app) hasSuffix:@" 보조 편집"]);
    KEY(140,0);
    // In the same organization again, the secondary tab merges back.
    tabPoint(app,tab,mainPoint);
    CHECK(hg_use_window(app,child) && organization(app) == personal);
    CHECK(hg_drop_tab(app,childTab,0,mainPoint[0],mainPoint[1]));
    CHECK(GET(24) == 0 && GET(22) == 0);
    KEY(38,0);
    CHECK(hg_close_window(app,child));
    CHECK(GET(21) == 0 && GET(24) == tabs + 1 && organization(app) == personal);
    testFirstChoice(app,ids,collection,shared);
}
