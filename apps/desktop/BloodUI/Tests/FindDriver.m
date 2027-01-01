#import <Foundation/Foundation.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import <assert.h>

extern void clickPart(uint64_t handle, HGAction op, NSInteger arg);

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

static void waitForFind(uint64_t app) {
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
    while ((!GET(HGFindResultCount) || !GET(HGSearchResultDocument)) && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        CHECK(hg_render(app,1));
    }
    [center removeObserver:observer];
    CHECK(GET(HGFindResultCount) && GET(HGSearchResultDocument) && GET(HGField) == HGSearch);
}

void test_find_events(uint64_t app, uint64_t first) {
    CHECK(r6_test_find_account_draft());
    KEY(HGFind,HGNoArgument);
    CHECK(GET(HGField) == HGFind && !GET(HGSearchResultDocument));
    SEND(HGMark,1,0,"번");
    KEY(HGNewline,HGPlainReturn);
    CHECK(GET(HGField) == HGFind && [readKey(HGTextBody) isEqualToString:@"번"]);
    INPUT("째");
    CHECK(hg_render(app,1) && GET(HGField) == HGFind);
    clickPart(app,HGFindNext,HGFindBackward);
    clickPart(app,HGToggleDocumentReplace,HGNoArgument);
    CHECK(GET(HGField) == HGReplaceInDocument);
    clickPart(app,HGFocusDocumentFind,HGFindField);
    CHECK(GET(HGField) == HGFind);
    KEY(HGCancel,HGNoArgument);
    CHECK(!GET(HGField) && GET(HGSelectionStart) == 5 && GET(HGSelectionLength) == 2);
    // Cache an earlier caret in this tab before replacing and leaving directly.
    SEND(HGSelect,0,0,"");
    uint64_t editedTab = GET(HGCurrentTab);
    KEY(HGNextTab,HGTabPosition);
    uint64_t otherTab = GET(HGCurrentTab);
    CHECK(otherTab != editedTab);
    KEY(HGSelectTab,editedTab);
    CHECK(!GET(HGSelectionStart) && !GET(HGSelectionLength));
    KEY(HGReplaceInDocument,HGNoArgument);
    CHECK(GET(HGField) == HGReplaceInDocument);
    INPUT("번");
    clickPart(app,HGReplaceDocumentMatch,HGNoArgument);
    KEY(HGSelectTab,otherTab);
    CHECK(!GET(HGField) && GET(HGCurrentTab) == otherTab);
    KEY(HGSelectTab,editedTab);
    CHECK(GET(HGSelectionStart) == 6 && !GET(HGSelectionLength));
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번"]);
    KEY(HGUndo,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번째"]);
    // Advanced sidebar search can still limit results to this document.
    KEY(HGSearch,HGNoArgument);
    KEY(HGFindOption,HGFindCurrentDocument);
    CHECK(GET(HGField) == HGSearch);
    INPUT("번째");
    waitForFind(app);
    // Switching to local find hides the preview without borrowing its term.
    KEY(HGFind,HGNoArgument);
    INPUT("한글");
    CHECK(GET(HGField) == HGFind && !GET(HGSearchResultDocument) && [readKey(HGTextBody) isEqualToString:@"한글"]);
    KEY(HGSearch,HGNoArgument);
    CHECK(GET(HGField) == HGSearch && [readKey(HGTextBody) isEqualToString:@"번째"]);
    CHECK(!GET(HGSearchResultDocument) && GET(HGCurrentTab) == editedTab);
    KEY(HGNextChoice,HGNoArgument);
    waitForFind(app);
    CHECK(clearX > 0 && clearY > 0);
    CHECK(hg_action(app,HGMouseDown,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_action(app,HGMouseUp,1,0,0,0,clearX-50,clearY,NULL,0));
    CHECK([readKey(HGTextBody) isEqualToString:@"번째"] && GET(HGSearchResultDocument));
    CHECK(hg_action(app,HGMouseDown,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_action(app,HGMouseUp,1,0,0,0,clearX,clearY,NULL,0));
    CHECK(hg_render(app,1) && !GET(HGSearchResultDocument) && !clearX && GET(HGField) == HGSearch && !readKey(HGTextBody).length);
    INPUT("번째");
    waitForFind(app);
    SEND(HGKeyStroke,HGKeyCommand,0,"\r");
    CHECK(!GET(HGField) && GET(HGSelectionStart) == 5 && !GET(HGSelectionLength));
    SEND(HGSelect,5,2,"");
    KEY(HGSearch,HGNoArgument);
    CHECK(!GET(HGSearchResultDocument) && GET(HGSelectionLength) == 2);
    KEY(HGFindOption,HGFindAllSpaces);
    KEY(HGFindOption,HGFindCaseSensitive);
    KEY(HGFindOption,HGFindCaseSensitive);
    CHECK(GET(HGField) == HGSearch);
    // Exercise the raw ABI with an unknown find command.
    CHECK(!hg_action(app,520,0,0,0,0,0,0,NULL,0));
    INPUT("회의 기록");
    uint64_t origin = GET(HGCurrentTab);
    // Browsing a title match leaves the original edit selection untouched.
    waitForFind(app);
    CHECK(GET(HGFindResultCount) == 1);
    clickPart(app, HGFindResult, 0);
    CHECK(GET(HGField) == HGSearch && GET(HGCurrentTab) == origin);
    KEY(HGNewline,HGPlainReturn);
    KEY(HGNewline,HGShiftReturn);
    CHECK(GET(HGField) == HGSearch && [readKey(HGTextBody) isEqualToString:@"회의 기록"]);
    KEY(HGNextChoice,HGNoArgument);
    CHECK(GET(HGDocument) == first && GET(HGCurrentTab) == origin);
    KEY(HGCancel,HGNoArgument);
    CHECK(hg_render(app,1) && !GET(HGSearchResultDocument) && GET(HGCurrentTab) == origin && !GET(HGField));
    CHECK([readKey(HGTextSelection) isEqualToString:@"번째"]);
    KEY(HGSearch,HGNoArgument);
    KEY(HGPreviousChoice,HGNoArgument);
    waitForFind(app);
    SEND(HGKeyStroke,HGKeyCommand,0,"\r");
    CHECK([readKey(HGTextBody) isEqualToString:@"본문"]);
    KEY(HGSearch,HGNoArgument);
    INPUT("본");
    INPUT("문");
    KEY(HGNextChoice,HGNoArgument);
    // Let the worker read the SQLite fixture and deliver the latest occurrence.
    waitForFind(app);
    SEND(HGKeyStroke,HGKeyCommand,0,"\r");
    CHECK(!GET(HGField) && GET(HGSelectionStart) == 0 && !GET(HGSelectionLength) && [readKey(HGTextBody) isEqualToString:@"본문"]);
    KEY(HGCancel,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"본문"]);
}

void test_file_find(uint64_t app) {
    KEY(HGReplaceInDocument,HGNoArgument);
    CHECK(GET(HGField) == HGFind && hg_render(app,1));
    INPUT("번째");
    KEY(HGTab,HGNoArgument);
    CHECK(GET(HGField) == HGReplaceInDocument);
    KEY(HGNewline,HGPlainReturn);
    SEND(HGMark,1,0,"번");
    KEY(HGNewline,HGPlainReturn);
    CHECK(GET(HGField) == HGReplaceInDocument);
    KEY(HGCancel,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번째"] && !GET(HGDirty));
    KEY(HGReplaceInDocument,HGNoArgument);
    INPUT("번");
    KEY(HGNewline,HGPlainReturn);
    KEY(HGCancel,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번"] && GET(HGSelectionStart) == 6 && !GET(HGSelectionLength));
    KEY(HGUndo,HGNoArgument);
    CHECK([readKey(HGTextBody) isEqualToString:@"한글\n두 번째"]);
    SEND(HGSelect,0,0,"");
}
