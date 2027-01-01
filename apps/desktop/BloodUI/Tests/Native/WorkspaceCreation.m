#import "InputView.h"
#import <assert.h>
#import <QuartzCore/QuartzCore.h>

static NSArray *explorerRows(HGInputView *view) {
    [view paint];
    NSData *data = [[view textForKey:HGTextControls] dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert([rows isKindOfClass:NSArray.class] && rows.count);
    return rows;
}

static NSDictionary *lookupRow(NSArray *rows, HGAction op, NSString *name) {
    for (NSDictionary *row in rows) {
        if ([row[@"op"] unsignedLongLongValue] == op && [row[@"label"] isEqualToString:name]) return row;
    }
    return nil;
}

static NSDictionary *requireRow(NSArray *rows, HGAction op, NSString *name) {
    NSDictionary *row = lookupRow(rows, op, name);
    if (!row) {
        fprintf(stderr, "탐색기에서 항목을 찾지 못했습니다. %s op=%llu\n", name.UTF8String, (unsigned long long)op);
        for (NSDictionary *item in rows) {
            fprintf(stderr, "%lld %s\n", [item[@"op"] longLongValue], [item[@"label"] UTF8String]);
        }
    }
    assert(row);
    return row;
}

static void clickRow(HGInputView *view, NSDictionary *row) {
    assert([row[@"enabled"] boolValue]);
    double x = [row[@"x"] doubleValue] + [row[@"w"] doubleValue] * 0.5;
    double y = [row[@"y"] doubleValue] + [row[@"h"] doubleValue] * 0.5;
    assert(([view send:(HGEvent){.op = HGMouseDown, .a = 1, .x = x, .y = y} text:nil]));
    assert(([view send:(HGEvent){.op = HGMouseUp, .a = 1, .x = x, .y = y} text:nil]));
}

static void submitName(HGInputView *view, NSString *name) {
    [view insertText:name replacementRange:NSMakeRange(NSNotFound, 0)];
    assert([view send:(HGEvent){.op = HGNewline} text:nil]);
}

static void pollWorkspace(HGInputView *view) {
    [NSThread sleepForTimeInterval:0.01];
    [view send:(HGEvent){.op = HGPoll, .b = YES} text:nil];
    assert(!blood_last_trap_code());
}

// Inspect the first frame after the form closes. Waiting for preview rows
// here would mask the disappearance of a previously visible workspace.
static NSArray *createWorkspace(HGInputView *view, NSString *name) {
    assert([view send:(HGEvent){.op = HGNewWorkspace} text:nil]);
    assert(hg_query(view.handle, HGField) == HGCreateWorkspace);
    submitName(view, name);
    for (unsigned i = 0; i < 1000 && hg_query(view.handle, HGField); ++i) pollWorkspace(view);
    if (hg_query(view.handle, HGField)) {
        fprintf(stderr, "워크스페이스 %s 생성 실패 %s\n", name.UTF8String, [view textForKey:HGTextMessage].UTF8String);
    }
    assert(!hg_query(view.handle, HGField) && !hg_query(view.handle, HGDocument));
    assert([view.window.title isEqualToString:@"dotbeam"]);
    NSArray *rows = explorerRows(view);
    requireRow(rows, HGSpaceHeader, name);
    return rows;
}

static void checkPosition(NSArray *rows, HGAction op, NSDictionary *before) {
    NSDictionary *after = requireRow(rows, op, before[@"label"]);
    assert([after[@"a"] isEqual:before[@"a"]] && [after[@"y"] isEqual:before[@"y"]]);
}

// Let the normal AppKit timer and worker callbacks drive the transition.
// Never inject a poll while preparing or timing a sample.
static void workspaceRunLoop(double deadline) {
    assert(CACurrentMediaTime() < deadline);
    [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    assert(!blood_last_trap_code());
}

static NSDictionary *timingRow(HGInputView *view, NSString *space, NSString *folder, NSString *name) {
    double deadline = CACurrentMediaTime() + 12;
    for (;;) {
        @autoreleasepool {
            NSArray *rows = explorerRows(view);
            NSDictionary *doc = lookupRow(rows, HGPreviewDocument, name);
            if (doc) return doc;
            // Older builds discard both disclosures. Preparation is outside the sample.
            NSDictionary *closed = lookupRow(rows, HGToggleSpace, [space stringByAppendingString:@" 펼치기"]);
            NSDictionary *collection = lookupRow(rows, HGPreviewCollection, folder);
            if (closed) clickRow(view, closed);
            else if (collection) clickRow(view, collection);
            else workspaceRunLoop(deadline);
            assert(CACurrentMediaTime() < deadline);
        }
    }
}

// As in Benchmarks.m, finish at frame submission, not display scanout.
static void timeWorkspace(HGInputView *view, const char *kind, int sample, NSDictionary *row,
                          uint64_t tab, uint64_t document, NSString *body) {
    assert(document && hg_query(view.handle, HGDocument) != document);
    double start = CACurrentMediaTime();
    if (row) clickRow(view, row);
    else assert(([view send:(HGEvent){.op = HGSelectTab, .a = tab} text:nil]));
    while (hg_query(view.handle, HGDocument) != document) workspaceRunLoop(start + 12);
    assert([[view textForKey:HGTextBody] isEqualToString:body]);
    [view paint];
    [CATransaction flush];
    double ms = (CACurrentMediaTime() - start) * 1000;
    printf("WORKSPACE_TIMING %s %02d %.3f ms\n", kind, sample + 1, ms);
    fflush(stdout);
}

static void benchmarkWorkspaceCreation(HGInputView *view) {
    uint64_t a = hg_query(view.handle, HGDocument);
    NSString *bodyA = [view textForKey:HGTextBody];
    assert(([view send:(HGEvent){.op = HGOpenDocument, .a = a} text:nil]));
    uint64_t tabA = hg_query(view.handle, HGCurrentTab);
    assert([view send:(HGEvent){.op = HGNewWorkspace} text:nil]);
    submitName(view, @"테스트 B");
    double deadline = CACurrentMediaTime() + 12;
    while (hg_query(view.handle, HGField)) workspaceRunLoop(deadline);
    requireRow(explorerRows(view), HGSpaceHeader, @"테스트 B");
    assert([view send:(HGEvent){.op = HGNewCollection} text:nil]);
    submitName(view, @"회의");
    uint64_t folder = [requireRow(explorerRows(view), HGToggleCollection, @"회의")[@"a"] unsignedLongLongValue];
    NSArray *names = @[@"둘째 노트", @"셋째 노트"];
    uint64_t docs[2], tabs[2];
    for (int i = 0; i < 2; ++i) {
        assert(([view send:(HGEvent){.op = HGNewDocument, .a = folder} text:nil]));
        submitName(view, names[i]);
        docs[i] = hg_query(view.handle, HGDocument);
        [view insertText:names[i] replacementRange:NSMakeRange(NSNotFound, 0)];
        assert([view flushEdits]);
        assert(([view send:(HGEvent){.op = HGOpenDocument, .a = docs[i]} text:nil]));
        tabs[i] = hg_query(view.handle, HGCurrentTab);
    }
    uint64_t tabB = tabs[1];
    for (NSString *kind in @[@"same", @"cross", @"tab", @"preview", @"sameAfter"]) {
        BOOL single = [kind isEqualToString:@"preview"];
        if (single) {
            // Keep the last tab until a preview has opened, since closing
            // the last remaining tab would also close the test window.
            for (NSNumber *tab in @[@(tabA), @(tabs[0])]) {
                assert(([view send:(HGEvent){.op = HGCloseTab, .a = tab.unsignedLongLongValue} text:nil]));
            }
            assert(hg_query(view.handle, HGTabCount) == 1);
        }
        for (int i = 0; i < 12; ++i) {
            @autoreleasepool {
                if ([kind hasPrefix:@"same"]) {
                    NSDictionary *row = requireRow(explorerRows(view), HGOpenDocument, names[i % 2]);
                    timeWorkspace(view, kind.UTF8String, i, row, 0, docs[i % 2], names[i % 2]);
                    continue;
                }
                BOOL toA = i % 2 == 0;
                NSDictionary *row = nil;
                if (![kind isEqualToString:@"tab"]) {
                    row = toA ? timingRow(view, @"개인 작업공간", @"노트", @"첫 노트")
                              : timingRow(view, @"테스트 B", @"회의", names[1]);
                }
                timeWorkspace(view, kind.UTF8String, i, row, toA ? tabA : tabB,
                              toA ? a : docs[1], toA ? bodyA : names[1]);
                if (single && i == 0) {
                    assert(([view send:(HGEvent){.op = HGCloseTab, .a = tabB} text:nil]));
                }
                if (single) assert(hg_query(view.handle, HGTabCount) == 1);
            }
        }
    }
}

// Only the disposable local profile reaches this check, after its restart
// and saved-body assertions. The second creation covers an inactive tree too.
void checkWorkspaceCreation(HGInputView *view) {
    if ([NSProcessInfo.processInfo.environment[@"R6_WORKSPACE_TIMING"] isEqualToString:@"1"]) {
        benchmarkWorkspaceCreation(view);
        return;
    }
    uint64_t original = hg_query(view.handle, HGDocument);
    NSString *body = [view textForKey:HGTextBody];
    NSArray *rows = explorerRows(view);
    NSDictionary *notes = requireRow(rows, HGToggleCollection, @"노트");
    if (lookupRow(rows, HGOpenDocument, @"첫 노트")) {
        assert(([view send:(HGEvent){.op = HGToggleCollection, .a = [notes[@"a"] unsignedLongLongValue]} text:nil]));
        assert(!lookupRow(explorerRows(view), HGOpenDocument, @"첫 노트"));
    }
    assert(([view send:(HGEvent){.op = HGToggleCollection, .a = [notes[@"a"] unsignedLongLongValue]} text:nil]));
    NSDictionary *first = requireRow(explorerRows(view), HGOpenDocument, @"첫 노트");
    assert([first[@"a"] unsignedLongLongValue] == original);

    rows = createWorkspace(view, @"테스트 B");
    checkPosition(rows, HGPreviewCollection, notes);
    checkPosition(rows, HGPreviewDocument, first);
    assert([view send:(HGEvent){.op = HGNewCollection} text:nil]);
    submitName(view, @"회의");
    NSDictionary *folder = requireRow(explorerRows(view), HGToggleCollection, @"회의");
    assert(([view send:(HGEvent){.op = HGNewDocument, .a = [folder[@"a"] unsignedLongLongValue]} text:nil]));
    submitName(view, @"둘째 노트");
    assert([view.window.title isEqualToString:@"dotbeam - 둘째 노트"]);
    rows = explorerRows(view);
    NSDictionary *second = requireRow(rows, HGOpenDocument, @"둘째 노트");
    checkPosition(rows, HGPreviewDocument, first);

    rows = createWorkspace(view, @"테스트 C");
    checkPosition(rows, HGPreviewCollection, notes);
    checkPosition(rows, HGPreviewDocument, first);
    checkPosition(rows, HGPreviewCollection, folder);
    checkPosition(rows, HGPreviewDocument, second);
    clickRow(view, requireRow(rows, HGPreviewDocument, @"첫 노트"));
    for (unsigned i = 0; i < 1000 && hg_query(view.handle, HGDocument) != original; ++i) pollWorkspace(view);
    assert(hg_query(view.handle, HGDocument) == original && [[view textForKey:HGTextBody] isEqualToString:body]);
    assert([view.window.title isEqualToString:@"dotbeam - 첫 노트"]);
    rows = explorerRows(view);
    checkPosition(rows, HGOpenDocument, first);
    checkPosition(rows, HGPreviewDocument, second);
    requireRow(rows, HGSpaceHeader, @"테스트 C");
    puts("새 워크스페이스 두 개 생성 후 기존 목록과 행 위치, 원래 문서 복귀 검사 통과");
}
