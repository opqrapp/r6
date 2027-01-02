#import "InputView.h"
#import <assert.h>

static const NSRange here = {NSNotFound, 0};

static void checkCaret(HGInputView *view) {
    NSRange selected = view.selectedRange, actual;
    NSString *text = [view textForKey:HGTextBody];
    assert(NSMaxRange(selected) <= text.length);
    NSRect rect = [view firstRectForCharacterRange:selected actualRange:&actual];
    assert(isfinite(rect.origin.x) && isfinite(rect.origin.y) && rect.size.height > 0);
    assert(actual.location != NSNotFound && NSMaxRange(actual) <= text.length);
    assert([view.accessibilityValue isEqualToString:text]);
    [view paint];
}

static void checkRenameNewline(void) {
    const HGAction fields[] = {HGRename, HGRenameOrganization, HGRenameWorkspace, HGDisplayName};
    for (size_t i = 0; i < sizeof(fields) / sizeof(fields[0]); i++) {
        HGAction field = fields[i];
        assert(!fieldAllowsNewline(field, NSEventTypeKeyDown, kVK_ANSI_O));
        assert(!fieldAllowsNewline(field, NSEventTypeKeyUp, kVK_Return));
        assert(fieldAllowsNewline(field, NSEventTypeKeyDown, kVK_Return));
        assert(fieldAllowsNewline(field, NSEventTypeKeyDown, kVK_ANSI_KeypadEnter));
        assert(fieldIgnoresRepeatedEnter(field, YES, YES));
        assert(panelConsumesCompositionKey(field));
    }
    assert(fieldAllowsNewline(HGIdle, NSEventTypeKeyDown, kVK_ANSI_O));
    assert(fieldAllowsNewline(HGNewDocument, NSEventTypeKeyDown, kVK_ANSI_O));
    assert(fieldAllowsNewline(HGNewCollection, NSEventTypeKeyDown, kVK_ANSI_O));
    assert(fieldAllowsNewline(HGDeleteOrganization, NSEventTypeKeyDown, kVK_ANSI_O));
}

static void checkComposition(HGInputView *view) {
    checkRenameNewline();
    const HGAction sharing[] = {HGShareModal, HGWorkspaceRead, HGWorkspaceWrite, HGReplaceWithViewer, HGReplaceWithEditor};
    for (size_t i = 0; i < sizeof(sharing) / sizeof(sharing[0]); i++) {
        assert(panelConsumesCompositionKey(sharing[i]));
        assert(fieldIgnoresRepeatedEnter(sharing[i], YES, YES));
        assert(!fieldIgnoresRepeatedEnter(sharing[i], YES, NO));
    }
    assert(panelConsumesCompositionKey(HGRename));
    assert(panelConsumesCompositionKey(HGRenameWorkspace));
    assert(panelConsumesCompositionKey(HGDisplayName));
    assert(fieldIgnoresRepeatedEnter(HGRename, YES, YES));
    assert(panelConsumesCompositionKey(HGSearch));
    assert(panelConsumesCompositionKey(HGFilterShortcuts));
    assert(panelConsumesCompositionKey(HGTrashFilter));
    assert(panelConsumesCompositionKey(HGTrashName));
    assert(panelConsumesCompositionKey(HGTrashParent));
    assert(panelConsumesCompositionKey(HGSwitchServer));
    assert(!panelConsumesCompositionKey(HGIdle));
    assert(fieldIgnoresRepeatedEnter(HGSwitchServer, YES, YES));
    assert(!fieldIgnoresRepeatedEnter(HGSwitchServer, YES, NO));
    assert(!fieldIgnoresRepeatedEnter(HGSwitchServer, NO, YES));
    assert(fieldIgnoresRepeatedEnter(HGReplaceInDocument, YES, YES));
    assert(!fieldIgnoresRepeatedEnter(HGFind, YES, YES));
    [view insertText:@"목요일 발" replacementRange:here];
    for (NSString *part in @[@"ㅅ", @"소", @"송"]) {
        [view setMarkedText:part selectedRange:NSMakeRange(1, 0) replacementRange:here];
        assert(view.hasMarkedText && view.markedRange.length == 1);
        checkCaret(view);
    }
    [view insertText:@"송" replacementRange:here];
    assert(!view.hasMarkedText && [[view textForKey:HGTextBody] isEqualToString:@"목요일 발송"]);
    assert([view send:(HGEvent){.op = HGNewline} text:nil]);
    [view insertText:@"다음 일정" replacementRange:here];
    NSString *body = [view textForKey:HGTextBody];
    assert([body isEqualToString:@"목요일 발송\n다음 일정"]);
    assert([view send:(HGEvent){.op = HGUndo} text:nil]);
    assert(![[view textForKey:HGTextBody] isEqualToString:body]);
    assert([view send:(HGEvent){.op = HGRedo} text:nil]);
    assert([[view textForKey:HGTextBody] isEqualToString:body]);
    NSRange actual;
    NSAttributedString *line = [view attributedSubstringForProposedRange:NSMakeRange(4, 2) actualRange:&actual];
    assert([line.string isEqualToString:@"발송"] && NSEqualRanges(actual, NSMakeRange(4, 2)));
    [view insertText:@"도착" replacementRange:actual];
    assert([[view textForKey:HGTextBody] hasPrefix:@"목요일 도착"]);
    checkCaret(view);
}

static void checkViewport(HGInputView *view) {
    NSString *text = [@"한글과 👩🏽‍💻, 줄바꿈 " stringByPaddingToLength:540 withString:@"가나다 " startingAtIndex:0];
    [view insertText:text replacementRange:here];
    NSSize original = view.window.contentView.bounds.size;
    for (NSNumber *width in @[@810, @1220, @900]) {
        [view.window setContentSize:NSMakeSize(width.doubleValue, 590)];
        [view.window displayIfNeeded];
        checkCaret(view);
    }
    [view.window setContentSize:original];
    NSString *current = [view textForKey:HGTextBody];
    assert([current containsString:text]);
    NSRange emoji = [current rangeOfString:@"👩🏽‍💻"];
    NSRange actual;
    NSAttributedString *unit = [view attributedSubstringForProposedRange:NSMakeRange(emoji.location + 1, 1)
                                                             actualRange:&actual];
    assert([unit.string isEqualToString:@"👩🏽‍💻"] && NSEqualRanges(emoji, actual));
}

static void checkBlockEdits(HGInputView *view) {
    assert([view send:(HGEvent){.op = HGSelectAll} text:nil]);
    [view insertText:@"회의" replacementRange:here];
    for (NSString *line in @[@"안건", @"다음 단계"]) {
        assert([view send:(HGEvent){.op = HGNewline} text:nil]);
        [view insertText:line replacementRange:here];
    }
    assert(([view send:(HGEvent){.op = HGSelect, .a = 3, .b = 2} text:nil]));
    assert([[view textForKey:HGTextSelection] isEqualToString:@"안건"]);
    assert([view send:(HGEvent){.op = HGTab} text:nil]);
    assert([[view textForKey:HGTextBody] isEqualToString:@"회의\n안건\n다음 단계"]);
    assert([view send:(HGEvent){.op = HGUndo} text:nil]);
    assert([view send:(HGEvent){.op = HGRedo} text:nil]);
    checkCaret(view);
}

extern void replayBloodViewport(HGInputView *view);

static void replaceEarlierRow(HGInputView *view) {
    for (NSString *first in @[@"대한민국", @"👩🏽‍💻"]) {
        assert([view send:(HGEvent){.op = HGSelectAll} text:nil]);
        [view insertText:[first stringByAppendingString:@"\n가"] replacementRange:here];
        [view setMarkedText:@"다" selectedRange:NSMakeRange(1, 0) replacementRange:here];
        [view insertText:@"X" replacementRange:NSMakeRange(0, first.length)];
        assert(!view.hasMarkedText && [[view textForKey:HGTextBody] isEqualToString:@"X\n가다"]);
        checkCaret(view);
    }
}

static void checkRange(HGInputView *view, uint64_t seed) {
    NSString *body = [view textForKey:HGTextBody];
    NSRange unit = [body rangeOfComposedCharacterSequenceAtIndex:(seed >> 32) % body.length];
    assert(([view send:(HGEvent){.op = HGSelect, .a = unit.location, .b = unit.length} text:nil]));
    NSRange actual;
    NSString *selected = [view attributedSubstringForProposedRange:view.selectedRange actualRange:&actual].string;
    assert(NSEqualRanges(actual, unit) && [selected isEqualToString:[body substringWithRange:unit]]);
    checkCaret(view);
}

static void exercise(HGInputView *view, uint64_t seed, NSInteger limit, NSString *mode) {
    printf("%s %llu · %ld\n", mode.UTF8String, seed, (long)limit);
    NSArray *units = @[@"가", @"👩🏽‍💻", @"é", @"ㄱ", @" ", @"줄"];
    assert([view send:(HGEvent){.op = HGSelectAll} text:nil]);
    [view insertText:@"가족 👨‍👩‍👧‍👦\n\n한글" replacementRange:here];
    for (NSInteger i = 1; i <= limit; ++i) {
        @autoreleasepool {
            seed = seed * 6364136223846793005ULL + 1;
            NSString *unit = units[(seed >> 32) % units.count];
            if ([mode isEqualToString:@"--ranges"]) checkRange(view, seed);
            if ([mode isEqualToString:@"--edges"]) {
                [view doCommandBySelector:seed & 1 ? @selector(moveToBeginningOfDocument:) : @selector(moveToEndOfDocument:)];
            }
            if ([mode isEqualToString:@"--composition"] || (seed & 3) == 0) {
                [view setMarkedText:@"ㅎ" selectedRange:NSMakeRange(1, 0) replacementRange:here];
                assert(view.hasMarkedText);
                [view setMarkedText:@"하" selectedRange:NSMakeRange(1, 0) replacementRange:here];
                checkCaret(view);
            }
            [view insertText:unit replacementRange:here];
            assert(!view.hasMarkedText);
            if ([mode isEqualToString:@"--viewport"] && i % 8 == 0) {
                [view.window setContentSize:NSMakeSize(630 + seed % 520, 340 + seed % 320)];
                [view.window displayIfNeeded];
                [view doCommandBySelector:@selector(moveUp:)];
                [view doCommandBySelector:@selector(moveDown:)];
            }
            if (i % 13 == 0) assert([view send:(HGEvent){.op = HGNewline} text:nil]);
            if (i % 11 == 0) {
                // Edits within 700 ms share one undo step. Undo and redo end
                // that group, so the next ⌘Z reverts only this deletion.
                assert([view send:(HGEvent){.op = HGUndo} text:nil]);
                assert([view send:(HGEvent){.op = HGRedo} text:nil]);
                NSString *before = [view textForKey:HGTextBody];
                [view doCommandBySelector:@selector(deleteBackward:)];
                assert([view send:(HGEvent){.op = HGUndo} text:nil]);
                assert([before isEqualToString:[view textForKey:HGTextBody]]);
            }
            if ([mode isEqualToString:@"--probes"]) {
                NSRange outside = NSMakeRange([view textForKey:HGTextBody].length + 1, 1), actual;
                assert(![view attributedSubstringForProposedRange:outside actualRange:&actual]);
                assert(actual.location == NSNotFound);
                if (i % 20 == 0) {
                    assert([view flushEdits]);
                    assert(!hg_query(view.handle, HGDirty));
                }
            }
            checkCaret(view);
        }
    }
}

static NSArray<NSNumber *> *defaultSeeds(NSString *mode) {
    if ([mode isEqualToString:@"--viewport"]) {
        return @[@42424, @77771, @318, @16, @20002, @261225, @909, @808, @707, @100000007];
    }
    if ([mode isEqualToString:@"--composition"]) {
        return @[@1408, @661, @345067, @770077, @247, @8128, @65537, @15, @29, @20261225];
    }
    if ([mode isEqualToString:@"--ranges"]) return @[@92000];
    return @[@103];
}

void checkBloodEditing(HGInputView *view, NSArray<NSString *> *arguments) {
    BOOL audit = [[arguments.firstObject lastPathComponent] isEqualToString:@"editing-audit"];
    NSMutableArray<NSString *> *args = [arguments mutableCopy];
    [args removeObjectAtIndex:0];
    [args removeObject:@"--no-motion"];
    if (!audit || !args.count) {
        checkComposition(view);
        checkViewport(view);
        checkBlockEdits(view);
        replaceEarlierRow(view);
        return;
    }
    NSString *option = args.firstObject;
    [args removeObjectAtIndex:0];
    if (!args.count && [option isEqualToString:@"--replay"]) return replayBloodViewport(view);
    if (!args.count && [option isEqualToString:@"--blocks"]) return checkBlockEdits(view);
    if (!args.count && [option isEqualToString:@"--crash"]) return replaceEarlierRow(view);
    NSArray *modes = @[@"--composition", @"--viewport", @"--ranges", @"--trial", @"--edges", @"--probes", @"--stress"];
    if (![modes containsObject:option]) exit(2);
    NSMutableArray *seeds = [NSMutableArray array];
    for (NSString *value in args) {
        NSScanner *scanner = [NSScanner scannerWithString:value];
        unsigned long long seed;
        if (![scanner scanUnsignedLongLong:&seed] || !scanner.isAtEnd) exit(2);
        [seeds addObject:@(seed)];
    }
    NSInteger limit = 200;
    if ([option isEqualToString:@"--trial"]) {
        if (seeds.count != 2 || [seeds.lastObject unsignedLongLongValue] > 200) exit(2);
        limit = [seeds.lastObject integerValue];
        if (limit < 1) exit(2);
        [seeds removeLastObject];
    }
    if (!seeds.count) [seeds addObjectsFromArray:defaultSeeds(option)];
    for (NSNumber *seed in seeds) exercise(view, seed.unsignedLongLongValue, limit, option);
}
