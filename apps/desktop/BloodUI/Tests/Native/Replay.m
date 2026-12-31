#import "InputView.h"
#import <assert.h>

// Reduced reproductions from the editing audit at abaebcb. Use the Blood
// host's minimum window size and its own UTF-16 selection and scroll geometry.
extern uint64_t test_viewport_fixture(NSInteger scenario);
static const NSRange here = {NSNotFound, 0};

static void resize(HGInputView *view, CGFloat width, CGFloat height) {
    [view.window setContentSize:NSMakeSize(width, height)];
    [view.window displayIfNeeded];
    [view paint];
}

static void replay(HGInputView *view, NSInteger scenario, NSString *path) {
    NSString *sample = @"가나다라마바사아자차카타파하";
    resize(view, 630, 340);
    assert([view flushEdits]);
    uint64_t document = test_viewport_fixture(scenario);
    [view poll];
    assert(([view send:(HGEvent){.op = HGOpenDocument, .a = document} text:nil]));
    [view doCommandBySelector:@selector(moveToEndOfDocument:)];
    // A trailing "jZ" must undo only that j, so it starts its own undo step.
    NSUInteger split = [path hasSuffix:@"jZ"] ? path.length - 2 : NSNotFound;
    NSString *expected = nil;
    NSRange expectedSelection = here;
    for (NSUInteger i = 0; i < path.length; ++i) {
        if (i == split) {
            assert([view send:(HGEvent){.op = HGUndo} text:nil]);
            assert([view send:(HGEvent){.op = HGRedo} text:nil]);
            expected = [view textForKey:HGTextBody];
            expectedSelection = view.selectedRange;
            assert(expected != nil);
        }
        switch ([path characterAtIndex:i]) {
            case 't': resize(view, 630, 640); break;
            case 'h': resize(view, 630, 480); break;
            case 'w': resize(view, 760, 640); break;
            case 'j': [view insertText:@"\n가\n나\n" replacementRange:here]; break;
            case 's': [view insertText:[sample stringByAppendingString:sample] replacementRange:here]; break;
            case 'b': [view doCommandBySelector:@selector(deleteWordBackward:)]; break;
            case 'B': [view doCommandBySelector:@selector(deleteBackward:)]; break;
            case 'l': [view doCommandBySelector:@selector(moveLeft:)]; break;
            case 'U': [view doCommandBySelector:@selector(moveUp:)]; break;
            case 'T': [view doCommandBySelector:@selector(insertTab:)]; break;
            case 'N': [view doCommandBySelector:@selector(insertNewline:)]; break;
            case 'Z': assert([view send:(HGEvent){.op = HGUndo} text:nil]); break;
            case 'i':
                for (NSString *part in @[@"ㅅ", @"서"]) {
                    [view setMarkedText:part selectedRange:NSMakeRange(1, 0) replacementRange:here];
                }
                [view insertText:@"설" replacementRange:here];
                break;
            case 'q': {
                assert([view flushEdits]);
                NSString *before = [view textForKey:HGTextBody];
                uint64_t doc = hg_query(view.handle, HGDocument);
                assert([view send:(HGEvent){.op = HGCloseTab} text:nil]);
                assert(([view send:(HGEvent){.op = HGOpenDocument, .a = doc} text:nil]));
                assert([before isEqualToString:[view textForKey:HGTextBody]]);
                [view doCommandBySelector:@selector(moveToEndOfDocument:)];
                break;
            }
            default: [view insertText:[path substringWithRange:NSMakeRange(i, 1)] replacementRange:here];
        }
        assert(!blood_last_trap_code());
    }
    if (expected != nil) {
        assert([expected isEqualToString:[view textForKey:HGTextBody]]);
        assert(NSEqualRanges(expectedSelection, view.selectedRange));
    }
    [view paint];
    NSRect caret = [view firstRectForCharacterRange:view.selectedRange actualRange:NULL];
    NSRect local = [view convertRect:[view.window convertRectFromScreen:caret] fromView:nil];
    assert(!NSIsEmptyRect(caret) && NSMinY(local) >= -1 && NSMaxY(local) <= NSHeight(view.bounds) + 1);
    printf("Blood 뷰포트 재현 통과 %s\n", path.UTF8String);
}

void replayBloodViewport(HGInputView *view) {
    replay(view, 1, @"tbsUTi");
    replay(view, 11, @"jljhq");
    replay(view, 11, @"BjjBtNw가jZ");
}
