#import <Foundation/Foundation.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import <assert.h>

static double clearX, clearY;

void record_find_clear(double x, double y) {
    clearX = x;
    clearY = y;
}

static NSString *findText(uint64_t app, HGTextKey key) {
    uint8_t data[128];
    size_t size = hg_text(app,key,data,sizeof(data));
    assert(size <= sizeof(data));
    return [[NSString alloc] initWithBytes:data length:size encoding:NSUTF8StringEncoding];
}

#define readKey(key) findText(app,key)
#define CHECK(expr) assert((expr) && !blood_last_trap_code())
#define SEND(op,a,b,str) CHECK(hg_action(app,op,a,b,UINT64_MAX,0,0,0,(const uint8_t *)(str),strlen(str)))
#define KEY(op,a) SEND(op,a,0,"")
#define INPUT(text) SEND(HGInsert,0,0,text)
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
        CHECK(!hg_action(app,HGPoll,0,0,0,ticket+1,0,0,NULL,0));
        (void)hg_action(app,HGPoll,0,0,0,ticket,0,0,NULL,0);
    }];
    while ((!GET(HGFindResultCount) || (preview && !GET(HGFindPreviewDocument))) && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        CHECK(hg_render(app,1));
    }
    [center removeObserver:observer];
    CHECK(GET(HGFindResultCount) && (GET(HGFindPreviewDocument) != 0) == preview && GET(HGField) == HGSearch);
}

void test_find_events(uint64_t app, uint64_t first) {
    KEY(HGFind,HGNoArgument);
    CHECK(GET(HGField) == HGSearch);
    INPUT("번째");
    waitForFind(app, YES);
    CHECK(clearX > 0 && clearY > 0);
    CHECK(hg_action(app,HGMouseDown,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_action(app,HGMouseUp,1,0,0,0,clearX-50,clearY,NULL,0));
    CHECK([readKey(HGTextBody) isEqualToString:@"번째"] && GET(HGFindPreviewDocument));
    CHECK(hg_action(app,HGMouseDown,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_action(app,HGMouseUp,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_render(app,1) && !GET(HGFindPreviewDocument) && !clearX && GET(HGField) == HGSearch && !readKey(HGTextBody).length);
    INPUT("번째");
    waitForFind(app, YES);
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGField) && GET(HGSelectionStart) == 5 && !GET(HGSelectionLength));
    SEND(HGSelect,5,2,"");
    KEY(HGSearch,HGNoArgument);
    KEY(HGFindOption,HGFindCaseSensitive);
    KEY(HGFindOption,HGFindCaseSensitive);
    CHECK(GET(HGField) == HGSearch);
    // Exercise the raw ABI with an unknown find command.
    CHECK(!hg_action(app,520,0,0,0,0,0,0,NULL,0));
    INPUT("회의 기록");
    uint64_t origin = GET(HGCurrentTab);
    // A title match never replaces the writing surface before Return.
    waitForFind(app, NO);
    CHECK(GET(HGFindResultCount) == 1);
    KEY(HGNextChoice,HGNoArgument);
    CHECK(GET(HGDocument) == first && GET(HGCurrentTab) == origin);
    KEY(HGCancel,HGNoArgument);
    CHECK(hg_render(app,1) && !GET(HGFindPreviewDocument) && GET(HGCurrentTab) == origin && !GET(HGField));
    CHECK([readKey(HGTextSelection) isEqualToString:@"번째"]);
    KEY(HGSearch,HGNoArgument);
    KEY(HGPreviousChoice,HGNoArgument);
    waitForFind(app, NO);
    KEY(HGNewline,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"본문"]);
    KEY(HGSearch,HGNoArgument);
    INPUT("본");
    INPUT("문");
    KEY(HGNextChoice,HGNoArgument);
    // Let the worker read the SQLite fixture and deliver the latest occurrence.
    waitForFind(app, NO);
    KEY(HGNewline,HGNoArgument);
    CHECK(!GET(HGField) && GET(HGSelectionStart) == 0 && !GET(HGSelectionLength) && [readKey(HGTextBody) isEqualToString:@"본문"]);
    KEY(HGCancel,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"본문"]);
}
