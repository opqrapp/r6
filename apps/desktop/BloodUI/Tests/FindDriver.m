#import <Foundation/Foundation.h>
#import "outline.h"
#import <assert.h>

extern void clickPart(uint64_t handle, NSInteger op, NSInteger arg);

static double clearX, clearY;

void record_find_clear(double x, double y) {
    clearX = x;
    clearY = y;
}

static NSString *findText(uint64_t app, uint64_t key) {
    uint8_t data[128];
    size_t size = hg_text(app,key,data,sizeof(data));
    assert(size <= sizeof(data));
    return [[NSString alloc] initWithBytes:data length:size encoding:NSUTF8StringEncoding];
}

#define readKey(key) findText(app,key)
#define CHECK(expr) assert((expr) && !blood_last_trap_code())
#define SEND(op,a,b,str) CHECK(hg_action(app,op,a,b,UINT64_MAX,0,0,0,(const uint8_t *)(str),strlen(str)))
#define KEY(op,a) SEND(op,a,0,"")
#define INPUT(text) SEND(3,0,0,text)
#define GET(id) hg_query(app,id)

static void waitForFind(uint64_t app, BOOL preview) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    CHECK(hg_render(app,1));
    // Deliver the ticket exactly as the host does, without a periodic store poll.
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id observer = [center addObserverForName:@"R6DesktopFindReady" object:nil queue:nil
                                 usingBlock:^(NSNotification *note) {
        uint64_t ticket = [note.userInfo[@"ticket"] unsignedLongLongValue];
        CHECK(ticket && [note.userInfo[@"window"] unsignedLongLongValue] == 0);
        CHECK(!hg_action(app,30,0,0,0,ticket+1,0,0,NULL,0));
        (void)hg_action(app,30,0,0,0,ticket,0,0,NULL,0);
    }];
    while ((!GET(86) || (preview && !GET(77))) && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        CHECK(hg_render(app,1));
    }
    [center removeObserver:observer];
    CHECK(GET(86) && (GET(77) != 0) == preview && GET(13) == 112);
}

void test_find_events(uint64_t app, uint64_t first) {
    CHECK(r6_test_find_account_draft());
    KEY(147,0);
    CHECK(GET(13) == 147 && !GET(77));
    SEND(2,1,0,"번");
    KEY(8,0);
    CHECK(GET(13) == 147 && [readKey(0) isEqualToString:@"번"]);
    INPUT("째");
    CHECK(hg_render(app,1) && GET(13) == 147);
    clickPart(app,44,1);
    clickPart(app,741,0);
    CHECK(GET(13) == 740);
    clickPart(app,742,0);
    CHECK(GET(13) == 147);
    KEY(5,0);
    CHECK(!GET(13) && GET(0) == 5 && GET(1) == 2);
    // Cache an earlier caret in this tab before replacing and leaving directly.
    SEND(1,0,0,"");
    uint64_t editedTab = GET(23);
    KEY(107,0);
    uint64_t otherTab = GET(23);
    CHECK(otherTab != editedTab);
    KEY(126,editedTab);
    CHECK(!GET(0) && !GET(1));
    KEY(740,0);
    CHECK(GET(13) == 740);
    INPUT("번");
    clickPart(app,743,0);
    KEY(126,otherTab);
    CHECK(!GET(13) && GET(23) == otherTab);
    KEY(126,editedTab);
    CHECK(GET(0) == 6 && !GET(1));
    CHECK([readKey(0) isEqualToString:@"한글\n두 번"]);
    KEY(6,0);
    CHECK([readKey(0) isEqualToString:@"한글\n두 번째"]);
    // Advanced sidebar search can still limit results to this document.
    KEY(112,0);
    KEY(511,13);
    CHECK(GET(13) == 112);
    INPUT("번째");
    waitForFind(app, YES);
    // Switching to local find hides the preview without borrowing its term.
    KEY(147,0);
    INPUT("한글");
    CHECK(GET(13) == 147 && !GET(77) && [readKey(0) isEqualToString:@"한글"]);
    KEY(112,0);
    CHECK(GET(13) == 112 && [readKey(0) isEqualToString:@"번째"]);
    KEY(511,13);
    waitForFind(app, YES);
    CHECK(clearX > 0 && clearY > 0);
    CHECK(hg_action(app,20,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_action(app,22,1,0,0,0,clearX-50,clearY,NULL,0));
    CHECK([readKey(0) isEqualToString:@"번째"] && GET(77));
    CHECK(hg_action(app,20,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_action(app,22,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_render(app,1) && !GET(77) && !clearX && GET(13) == 112 && !readKey(0).length);
    INPUT("번째");
    waitForFind(app, YES);
    KEY(8,0);
    CHECK(!GET(13) && GET(0) == 5 && !GET(1));
    SEND(1,5,2,"");
    KEY(112,0);
    KEY(511,2);
    KEY(511,2);
    CHECK(GET(13) == 112);
    CHECK(!hg_action(app,520,0,0,0,0,0,0,NULL,0));
    INPUT("회의 기록");
    uint64_t origin = GET(23);
    // A title match never replaces the writing surface before Return.
    waitForFind(app, NO);
    CHECK(GET(86) == 1);
    KEY(122,0);
    CHECK(GET(9) == first && GET(23) == origin);
    KEY(5,0);
    CHECK(hg_render(app,1) && !GET(77) && GET(23) == origin && !GET(13));
    CHECK([readKey(1) isEqualToString:@"번째"]);
    KEY(112,0);
    KEY(121,0);
    waitForFind(app, NO);
    KEY(8,0);
    CHECK([readKey(0) isEqualToString:@"본문"]);
    KEY(112,0);
    INPUT("본");
    INPUT("문");
    KEY(122,0);
    // Let the worker read the SQLite fixture and deliver the latest occurrence.
    waitForFind(app, NO);
    KEY(8,0);
    CHECK(!GET(13) && GET(0) == 0 && !GET(1) && [readKey(0) isEqualToString:@"본문"]);
    KEY(5,0);
    CHECK([readKey(0) isEqualToString:@"본문"]);
}

void test_file_find(uint64_t app) {
    KEY(740,0);
    CHECK(GET(13) == 147 && hg_render(app,1));
    INPUT("번째");
    KEY(24,0);
    CHECK(GET(13) == 740);
    KEY(8,0);
    SEND(2,1,0,"번");
    KEY(8,0);
    CHECK(GET(13) == 740);
    KEY(5,0);
    CHECK([readKey(0) isEqualToString:@"한글\n두 번째"] && !GET(11));
    KEY(740,0);
    INPUT("번");
    KEY(8,0);
    KEY(5,0);
    CHECK([readKey(0) isEqualToString:@"한글\n두 번"] && GET(0) == 6 && !GET(1));
    KEY(6,0);
    CHECK([readKey(0) isEqualToString:@"한글\n두 번째"]);
    SEND(1,0,0,"");
}
