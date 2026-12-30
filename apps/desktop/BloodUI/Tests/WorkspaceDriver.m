#import <Foundation/Foundation.h>
#import "outline.h"
#import <assert.h>
#import <math.h>

extern void test_control_events(uint64_t app);
extern void test_selection_toolbar(uint64_t app);
extern void test_picture_events(uint64_t app);
extern void record_picture(double x, double y, double w, double h);
extern uint64_t test_init(void);
extern bool test_open_outline(uint64_t, const uint8_t *, size_t);
extern void dp_close_file(uint64_t);
extern uint64_t test_desktop_service(void);
extern bool test_saved_autosave(uint64_t id);
static uint64_t app;
static size_t labels, quads;
static BOOL hasExplorer, renderingThumbnail;
extern void test_find_events(uint64_t app, uint64_t first);
extern void record_find_clear(double x, double y);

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
    hasExplorer = NO;
    record_find_clear(0, 0);
}
void hg_os_clip(uint64_t canvas, double x, double y, double w, double h) {
    assert(canvas == 1 && isfinite(x + y + w + h) && w > 0 && h > 0);
}
void hg_os_fill(uint64_t canvas, double x, double y, double w, double h,
                double radius, uint64_t rgb, double opacity, bool body, bool floating) {
    assert(opacity > 0 && opacity <= 1);
    (void)floating;
    assert(canvas == 1 && isfinite(x + y + w + h) && radius >= 0 && rgb <= 0xffffff);
    (void)body;
    quads++;
}
void hg_os_text(uint64_t canvas, double x, double y, double w, double size, uint64_t rgb,
                double opacity, bool body, bool center, uint64_t face, bool floating, const uint8_t *data, size_t count) {
    (void)floating;
    assert(canvas == 1 && isfinite(x + y + w + size) && rgb <= 0xffffff && face < 18 && opacity >= 0 && opacity <= 1);
    (void)body;
    (void)center;
    NSString *label = [[NSString alloc] initWithBytes:data length:count encoding:NSUTF8StringEncoding];
    assert(label);
    if ([label isEqualToString:@"탐색기"]) hasExplorer = YES;
    labels++;
}
void hg_os_image(uint64_t canvas, uint64_t document, uint64_t key, double x, double y, double w, double h, double opacity, bool floating) {
    assert(canvas == 1 && document && key && !floating && isfinite(x + y + w + h) && w > 0 && h > 0);
    assert(opacity > 0 && opacity <= 1);
    record_picture(x, y, w, h);
}
bool hg_os_present(uint64_t canvas) { return canvas == 1 && labels && quads; }

static NSString *readKey(uint64_t key) {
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
        NSLog(@"%@",readKey(4));
        abort();
    }
}
#define CHECK(expr) verify((expr), __LINE__)
#define SEND(op,a,b,str) CHECK(hg_action(app,op,a,b,UINT64_MAX,0,0,0,(const uint8_t *)(str),strlen(str)))
#define KEY(op,a) SEND(op,a,0,"")
#define INPUT(text) SEND(3,0,0,text)
#define GET(id) hg_query(app,id)

static void editing(void) {
    CHECK(GET(10) == 1 && GET(9) != 0);
    CHECK(hg_render(app,1) && labels >= 3 && symbols >= 20 && hasExplorer);
    SEND(2,1,0,"ㅎ");
    SEND(2,1,0,"한");
    CHECK(GET(2) == 0 && GET(3) == 1);
    double rect[6];
    CHECK(hg_rect(app,1,0,rect,6));
    CHECK(hg_hit(app,rect[0],rect[1]+10) == 1);
    INPUT("한글");
    CHECK(!hg_motion_clock(app, 1000, true));
    CHECK(GET(18) && !GET(82));
    KEY(8,0);
    CHECK(GET(82) && hg_motion_clock(app, 1070, true) && hg_render(app, 1));
    double moving[6], settled[6];
    CHECK(hg_rect(app, GET(0), 0, moving, 6));
    CHECK(!hg_motion_clock(app, 1155, true) && !GET(82));
    CHECK(hg_rect(app, GET(0), 0, settled, 6) && !memcmp(moving, settled, sizeof(moving)));
    INPUT("두 번째");
    CHECK(GET(82) && hg_motion_clock(app, 1200, true));
    CHECK(!hg_motion_clock(app, 1201, false) && !GET(82));
    KEY(41,9);
    KEY(42,0);
    SEND(1,0,2,"");
    test_selection_toolbar(app);
    CHECK(GET(11));
    KEY(140,0);
    CHECK(!GET(11));
    CHECK([readKey(0) isEqualToString:@"한글\n두 번째"]);
    CHECK([readKey(3) containsString:@"formatting"]);
    KEY(590,0);
    CHECK(GET(66) && [readKey(0) isEqualToString:@"한글"]);
    KEY(590,0);
    CHECK(!GET(66) && !GET(11) && [readKey(0) isEqualToString:@"한글\n두 번째"]);
    SEND(1,0,0,"");
    SEND(35,3,0,"l");
    CHECK(GET(0) == 0 && GET(1) == 3);
    KEY(592,0);
    CHECK(GET(29));
    KEY(592,0);
    CHECK(!GET(29));
    KEY(600,0);
    CHECK(hg_render(app,1));
    KEY(600,0);
    KEY(595,0);
    KEY(6,0);
    KEY(7,0);
    KEY(140,0);
}

static void workspace(void) {
    uint64_t first = GET(9);
    KEY(115,0);
    CHECK(GET(13) == 115);
    SEND(2,1,0,"회");
    INPUT("회의 기록");
    KEY(8,0);
    CHECK(!GET(13) && GET(9) != first && [readKey(2) isEqualToString:@"회의 기록"]);
    INPUT("본");
    KEY(31,1); // Timer submission must not release the dirty edit before acknowledgement.
    CHECK(GET(11));
    INPUT("문");
    KEY(31,0); // Window close joins the first commit and saves the later edit.
    CHECK(!GET(11) && test_saved_autosave(GET(9)));
    KEY(103,0);
    CHECK(hg_render(app,1));
    KEY(100,first);
    CHECK([readKey(0) isEqualToString:@"한글\n두 번째"]);
    test_find_events(app, first);
    KEY(117,0);
    INPUT("주간 회의");
    KEY(8,0);
    CHECK([readKey(2) isEqualToString:@"주간 회의"]);
    KEY(115,0);
    INPUT("취소 제목");
    KEY(5,0);
    CHECK([readKey(2) isEqualToString:@"주간 회의"]);
    KEY(118,1);
    CHECK(GET(15));
    CHECK(GET(72) && GET(71));
    KEY(118,20);
    CHECK(hg_environment(app,0,1,0x0a84ff) && GET(15) && !GET(71));
    KEY(118,21);
    CHECK(!GET(15) && GET(70) == 1);
    CHECK(!hg_environment(app,3,0,0));
    KEY(118,1);
    CHECK(GET(15) && GET(72) && GET(70) == 1);
    KEY(118,2);
    KEY(109,6);
    CHECK(hg_render(app,1));
    KEY(130,0);
    CHECK(hg_render(app,1));
    KEY(109,1);
    KEY(113,0);
    INPUT("새 폴더");
    KEY(8,0);
    CHECK(GET(13) == 116);
    INPUT("초안 자료");
    KEY(8,0);
    KEY(140,0);
    CHECK(!GET(11));
}

static void linkedDocuments(void) {
    KEY(115,0);
    INPUT("원본");
    KEY(8,0);
    uint64_t source = GET(9);
    INPUT("/page");
    KEY(8,0);
    CHECK(GET(13) == 157);
    INPUT("새로 연결한 문서");
    KEY(8,0);
    uint64_t linked = GET(9);
    CHECK(linked != source && [readKey(2) isEqualToString:@"새로 연결한 문서"]);
    KEY(100,source);
    CHECK(GET(6) == 1);
    KEY(15,0);
    CHECK([readKey(1) containsString:@"새로 연결한 문서"]);
    CHECK(hg_render(app,1));
    KEY(14,3);
    KEY(8,0);
    INPUT("전달할 행");
    KEY(184,0);
    CHECK(hg_render(app,1) && GET(9) == source);
    SEND(184,linked,source,"");
    CHECK([readKey(0) containsString:@"전달할 행"]);
    KEY(100,source);
    KEY(14,3);
    KEY(183,linked);
    CHECK(GET(9) == linked);
    KEY(100,source);
    CHECK(![readKey(0) containsString:@"전달할 행"]);
    KEY(109,7);
    CHECK(hg_render(app,1));
    KEY(109,1);
    KEY(150,0);
    INPUT("댓글 테스트");
    KEY(8,0);
    CHECK(GET(13) == 0);
    CHECK(hg_render(app,1));
    KEY(109,1);
}

static void standalone(void) {
    uint64_t workspace = app;
    NSString *body = readKey(0);
    NSData *data = [readKey(3) dataUsingEncoding:NSUTF8StringEncoding];
    CHECK(test_open_outline(500,data.bytes,data.length));
    app = hg_file_open(500, (const uint8_t *)"test.r6", 7, data.bytes, data.length);
    CHECK(app && GET(20) && [readKey(0) isEqualToString:body]);
    CHECK(hg_render(app,1) && !hasExplorer);
    SEND(2,1,0,"ㄱ");
    CHECK(GET(3) == 1 && !hg_file_close(app));
    INPUT("가");
    CHECK(GET(11) && !hg_file_close(app));
    CHECK(!hg_action(app,115,0,0,0,0,0,0,(const uint8_t *)"",0));
    KEY(6,0);
    CHECK([readKey(0) isEqualToString:body]);
    CHECK(hg_query(workspace, 2) == UINT64_MAX);
    CHECK(!hg_file_close(workspace));
    KEY(187,0);
    INPUT("다시 읽기");
    KEY(8,0);
    CHECK(!GET(11) && hg_file_close(app));
    dp_close_file(500);
    app = workspace;
    CHECK(!GET(20) && !GET(11) && [readKey(0) isEqualToString:body]);
    uint64_t clean = hg_file_open(501, (const uint8_t *)"copy.r6",7,data.bytes,data.length);
    CHECK(clean && hg_file_close(clean));
}

static void persistence(void) {
    KEY(143,0);
    CHECK(GET(12) == 143 && [readKey(5) containsString:@"새로 연결한 문서"]);
    KEY(34,0);
    uint64_t before = GET(24);
    CHECK(hg_action(app,106,0,1,0,0,0,0,NULL,0));
    CHECK(GET(24) == before + 1 && !GET(13) && [readKey(2) hasPrefix:@"제목 없음 "]);
    // Closing the last view of an unsaved private tab requires a fresh confirmation.
    KEY(101,0);
    CHECK(GET(12) == 649 && GET(83) && GET(24) == before + 1);
    NSDictionary *prompt = [NSJSONSerialization JSONObjectWithData:[readKey(5) dataUsingEncoding:NSUTF8StringEncoding]
                                                          options:0 error:nil];
    KEY(34,0);
    const char *ticket = [prompt[@"token"] UTF8String];
    CHECK(ticket && !hg_action(app,650,1,0,0,0,0,0,(const uint8_t *)"bad",3));
    SEND(650,0,0,ticket);
    CHECK(!GET(83) && GET(24) == before + 1);
    KEY(101,0);
    prompt = [NSJSONSerialization JSONObjectWithData:[readKey(5) dataUsingEncoding:NSUTF8StringEncoding]
                                             options:0 error:nil];
    KEY(34,0);
    ticket = [prompt[@"token"] UTF8String];
    CHECK(ticket);
    SEND(650,1,0,ticket);
    for (int step = 0; GET(83) && step < 100; step++) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
        (void)hg_action(app,30,0,0,0,0,0,0,NULL,0);
    }
    CHECK(!GET(83) && GET(24) == before);
    KEY(230,0);
    INPUT("개인 메모");
    KEY(8,0);
    CHECK([readKey(2) isEqualToString:@"개인 메모"]);
    INPUT("저장한 내용");
    KEY(140,0);
    INPUT("추가 입력");
    KEY(187,0);
    INPUT("다시 읽기");
    KEY(8,0);
    CHECK([readKey(0) isEqualToString:@"저장한 내용"]);
    KEY(130,0);
    // A single stroke stays pending for Return or a second stroke.
    SEND(262,0,0,"");
    SEND(35,1,0,"n");
    CHECK(GET(16) && !GET(13));
    SEND(35,0,0,"\r");
    CHECK(!GET(16) && !GET(13));
    SEND(263,0,0,"");
    SEND(35,1,0,"k");
    SEND(35,0,0,"\x1b");
    CHECK(!GET(16) && !GET(13));
    SEND(262,0,0,"");
    SEND(35,1,0,"k");
    KEY(17,0);
    CHECK(hg_render(app,1));
    KEY(17,1);
    SEND(35,0,0,"x");
    SEND(35,0,0,"\r");
    CHECK(GET(16) && !GET(13));
    SEND(269,0,13,"");
    SEND(35,0,0,"a");
    CHECK(GET(16) && !GET(13));
    SEND(35,2,0,"\t");
    CHECK(GET(13) == 261 && !GET(16));
    INPUT("hasDocument && editorLangId =~ /^r6$/i");
    KEY(8,0);
    CHECK(!GET(13));
    // The sheet owns command keys until it closes.
    SEND(35,1,0,"k");
    CHECK(!GET(19) && !GET(16) && hg_shortcut_table(app));
    KEY(114,0);
    CHECK(!hg_shortcut_table(app));
    SEND(35,1,0,"k");
    CHECK(GET(19) && GET(16));
    KEY(37,0);
    CHECK(!GET(19));
    KEY(118,9);
    KEY(118,13);
    INPUT("~>");
    KEY(8,0);
    CHECK(GET(13) == 193 && GET(6) == 0);
    INPUT("⇒");
    KEY(8,0);
    CHECK(!GET(13));
    KEY(118,15);
    KEY(141,0);
    CHECK(GET(13) == 141);
    INPUT("검증 사본");
    KEY(8,0);
    CHECK([readKey(2) isEqualToString:@"검증 사본"]);
    uint64_t doc = GET(9);
    KEY(32,0);
    CHECK(GET(9) == doc && GET(15));
    SEND(35,1,0,"k");
    CHECK(GET(19));
    SEND(35,0,0,"a");
    CHECK(GET(13) == 115);
    KEY(5,0);
    CHECK(hg_render(app,1));
}

static void windows(void) {
    uint64_t original = GET(9);
    uint64_t tab = GET(23);
    uint64_t count = GET(24);
    double bounds[8];
    CHECK(hg_tab_bounds(app, tab, bounds, 8));
    CHECK(hg_tab_strip(app, bounds[2], bounds[3]));
    CHECK(!hg_tab_strip(app, 450, 200));
    CHECK(hg_action(app,20,1,0,0,0,bounds[2],bounds[3],NULL,0));
    CHECK(GET(26) == tab && hg_tab_hover(app, tab, 450, 200));
    KEY(5,0);
    CHECK(GET(26) == 0 && GET(23) == tab && GET(24) == count);
    renderingThumbnail = YES;
    CHECK(hg_tab_render(app, tab, 1) && labels >= 2 && quads >= 3);
    renderingThumbnail = NO;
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
    CHECK([readKey(0) hasSuffix:@"창 간 편집"]);
    KEY(6,0);
    CHECK(hg_use_window(app,child) && ![readKey(0) hasSuffix:@"창 간 편집"]);
    KEY(7,0);
    CHECK([readKey(0) hasSuffix:@"창 간 편집"]);
    KEY(140,0);
    CHECK(!hg_drop_tab(app,other,UINT64_MAX,450,200));
    CHECK(GET(24) == 1 && GET(21) == child);
    CHECK(!hg_drop_tab(app,other,0,450,200));
    CHECK(GET(24) == 1 && GET(21) == child && GET(23) == other);
    CHECK(hg_drop_tab(app,other,0,bounds[2],bounds[3]));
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

uint64_t hg_os_run(uint64_t h, double w, double height, double minW, double minH) {
    assert(h && w >= minW && height >= minH);
    app = h;
    CHECK(test_init() == 1);
    KEY(32,0);
    KEY(17,1);
    test_control_events(app);
    editing();
    standalone();
    workspace();
    linkedDocuments();
    persistence();
    windows();
    KEY(5,0);
    CHECK(GET(29) && hg_render(app,1));
    NSString *before = readKey(0);
    INPUT("모드에서 무시할 입력");
    CHECK([readKey(0) isEqualToString:before]);
    KEY(15,0);
    NSString *selected = readKey(6);
    CHECK(selected.length > 0);
    KEY(40,9);
    CHECK(![readKey(0) isEqualToString:before]);
    KEY(6,0);
    // BikeChecks: Undo after duplicating rows restores the original outline selection.
    CHECK(GET(29) && [readKey(0) isEqualToString:before] && [readKey(6) isEqualToString:selected]);
    KEY(5,0);
    CHECK(!GET(29));
    test_picture_events(app);
    KEY(33,0);
    return 73;
}

int main(void) {
    @autoreleasepool {
        assert(blood_thread_enter() == 0);
        assert(test_desktop_service() == 1);
        uint64_t code = hg_main();
        if (blood_last_trap_code()) fprintf(stderr,"%s\n",blood_last_trap_msg());
        assert(!blood_last_trap_code() && code == 73);
        blood_thread_leave();
        puts("Blood UI · 한글 · 실제 SQLite · 서식 · 탭과 분할 · 찾기 · 명령 팔레트 통합 통과");
    }
}
