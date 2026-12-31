#import "PasteboardText.h"
#import "FormattedPaste.h"
#import <assert.h>

static NSArray *codeRows(HGFormattedPaste *paste) {
    NSData *data = [paste.clip dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *clip = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    data = [clip[@"document"] dataUsingEncoding:NSUTF8StringEncoding];
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"rows"];
}

static void checkBoundary(NSString *source, BOOL explicitMarkdown) {
    HGFormattedPaste *paste = HGMarkdownPaste(source, explicitMarkdown);
    assert(paste.localLinks.count == 1 && !paste.needsConfirmation);
    assert([paste.localLinks.allValues.firstObject.path isEqual:@"/tmp/real"]);
    NSArray *rows = codeRows(paste);
    assert([rows.lastObject[@"text"] isEqual:@"실제"]);
    BOOL found = NO;
    for (NSDictionary *row in rows) {
        if (![row[@"style"] isEqual:@(HGStyleCodeBlock)]) continue;
        assert([row[@"text"] containsString:@"[code](file:///tmp/test)"]);
        found = YES;
    }
    assert(found);
}

static void checkLiteralFences(void) {
    for (NSString *sample in @[@"\t~~~\n\texample\n\t~~~", @"~~~\n[code](file:///tmp/no)",
                               @"    ~~~\n[code](file:///tmp/no)\n    ~~~",
                               @"> ~~~\n> [code](file:///tmp/no)"]) {
        assert(!HGMarkdownPaste(sample, NO));
        for (NSString *slash in @[@"", @"\\"]) {
            NSString *text = [NSString stringWithFormat:@"[real]%@(file:///tmp/private)\n\n%@", slash, sample];
            HGFormattedPaste *paste = HGMarkdownPaste(text, NO);
            assert(paste.clip && paste.localLinks.count == 1 && paste.needsConfirmation == (slash.length > 0));
            assert([paste.localLinks.allValues.firstObject.path isEqual:@"/tmp/private"]);
            assert([paste.plainText isEqual:[@"real\n\n" stringByAppendingString:sample]]);
        }
    }
    checkBoundary(@"~~~\n    ~~~\n[code](file:///tmp/test)\n~~~\n[실제](file:///tmp/real)", NO);
    NSString *text = @"\t~~~\n\t[code](file:///tmp/no)\n\t~~~\n[real]\\(file:///tmp/private)";
    HGFormattedPaste *paste = HGMarkdownPaste(text, NO);
    assert(paste.clip && paste.localLinks.count == 1 && paste.needsConfirmation);
    assert([paste.plainText isEqual:@"\t~~~\n\t[code](file:///tmp/no)\n\t~~~\nreal"]);
}

static void checkLineBreaks(void) {
    for (NSString *separator in @[@"\r\n", @"\r", @"\n", @"\v", @"\f", @"\u0085", @"\u2028", @"\u2029"]) {
        for (NSString *slash in @[@"", @"\\"]) {
            NSString *text = [NSString stringWithFormat:@"[자료]%@(file:///tmp/personal)%@설명", slash, separator];
            HGFormattedPaste *paste = HGMarkdownPaste(text, NO);
            assert(paste.clip && paste.localLinks.count == 1 && paste.needsConfirmation == (slash.length > 0));
            assert([paste.plainText isEqual:@"자료\n설명"]);
        }
    }
}

static HGExternalPaste *readCodeItem(NSString *source, NSPasteboardType type) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    if ([type isEqual:NSPasteboardTypeHTML]) {
        NSString *html = [source stringByReplacingOccurrencesOfString:@"\n" withString:@"<br>"];
        assert([item setString:html forType:type]);
    } else if ([type isEqual:NSPasteboardTypeRTF]) {
        NSAttributedString *text = [[NSAttributedString alloc] initWithString:source];
        assert([item setData:[text RTFFromRange:NSMakeRange(0, text.length) documentAttributes:@{}] forType:type]);
    } else {
        assert([item setString:source forType:type]);
    }
    return HGReadExternalPaste(item);
}

static void testInlineAndListBoundaries(void) {
    for (NSString *prefix in @[@"", @"# 제목\n"]) {
        for (NSString *sample in @[@"```foo``` · ", @"```[예시](file:///tmp/sample)``` · ",
                                   @"```foo` 잘못된 정보\n", @"- ```sh\n  echo x\n\n",
                                   @"- ```sh\n  [예시](file:///tmp/sample)\n\n"]) {
            for (NSString *slash in @[@"", @"\\"]) {
                NSString *source = [NSString stringWithFormat:@"%@%@[자료]%@(file:///tmp/private)", prefix, sample, slash];
                for (NSString *type in @[NSPasteboardTypeString, @"public.markdown", NSPasteboardTypeHTML, NSPasteboardTypeRTF]) {
                    HGExternalPaste *paste = readCodeItem(source, type);
                    assert(!paste.blockedLocalPaste);
                    if (slash.length && [type isEqual:@"public.markdown"]) {
                        assert(!paste.localLinks.count && !paste.needsConfirmation && [paste.rendered containsString:@"]\\("]);
                        continue;
                    }
                    assert(paste.localLinks.count == 1 && paste.needsConfirmation == (slash.length > 0));
                    assert([paste.localLinks.allValues.firstObject.path isEqual:@"/tmp/private"]);
                    assert(![paste.clip containsString:@"private"] && [paste.rendered hasSuffix:@"자료"]);
                    if ([sample containsString:@"예시"]) assert([paste.rendered containsString:@"[예시](file:///tmp/sample)"]);
                }
                NSString *invalid = [@"\ue001\n" stringByAppendingString:source];
                assert(readCodeItem(invalid, NSPasteboardTypeString).blockedLocalPaste);
            }
        }
    }
    NSString *sequence = @"- ```sh\n  echo x\n\n[자료](file:///tmp/private)\n```\n[A](file:///tmp/sample)\n```";
    HGExternalPaste *paste = readCodeItem(sequence, NSPasteboardTypeString);
    assert(paste.localLinks.count == 1 && [paste.localLinks.allValues.firstObject.path isEqual:@"/tmp/private"]);
    assert([paste.rendered containsString:@"[A](file:///tmp/sample)"]);
}

void testMarkdownCode(void) {
    testInlineAndListBoundaries();
    checkLiteralFences();
    checkLineBreaks();
    HGFormattedPaste *paste = HGMarkdownPaste(@"개요\n\n    [app](file:///tmp/a)", YES);
    assert(paste.clip && !paste.localLinks.count && [codeRows(paste).lastObject[@"style"] isEqual:@(HGStyleCodeBlock)]);
    assert([codeRows(paste).lastObject[@"text"] isEqual:@"[app](file:///tmp/a)"]);
    checkBoundary(@"개요\n\n    [code](file:///tmp/test)\n\n    [sample](file:///tmp/no)\n[실제](file:///tmp/real)", YES);
    checkBoundary(@"\t[code](file:///tmp/test)\n[실제](file:///tmp/real)", YES);
    checkBoundary(@">     [code](file:///tmp/test)\n[실제](file:///tmp/real)", YES);
    checkBoundary(@"- 자료\n\n      [code](file:///tmp/test)\n[실제](file:///tmp/real)", YES);
    for (NSNumber *mode in @[@YES, @NO]) {
        checkBoundary(@"> ```\n> [code](file:///tmp/test)\n> ````\n[실제](file:///tmp/real)", mode.boolValue);
        checkBoundary(@">> ~~~swift\n> > [code](file:///tmp/test)\n>> ~~~\n[실제](file:///tmp/real)", mode.boolValue);
        checkBoundary(@"- A\n  - B\n    ```\n    [code](file:///tmp/test)\n    ```\n[실제](file:///tmp/real)", mode.boolValue);
        checkBoundary(@"- ```\n  [code](file:///tmp/test)\n  ```\n[실제](file:///tmp/real)", mode.boolValue);
    }
    paste = HGMarkdownPaste(@"개요\n    [하위](file:///tmp/child)", NO);
    assert(paste.localLinks.count == 1 && [codeRows(paste).lastObject[@"parent"] isEqual:@1]);
}
