#import "PasteboardText.h"
#import "FormattedPaste.h"
#import <assert.h>

static NSDictionary *decode(NSString *json) {
    assert(json.length);
    return [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
}

static NSDictionary *document(HGFormattedPaste *paste) {
    NSDictionary *clip = decode(paste.clip);
    assert([clip[@"version"] isEqual:@1] && [clip[@"external"] boolValue] && ![clip[@"rows"] boolValue]);
    return decode(clip[@"document"]);
}

static void testHeadingParents(void) {
    HGFormattedPaste *paste = [HGFormattedPaste new];
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:@"행"];
    [paste append:text style:HGStyleHeading2 depth:0 language:nil];
    [paste append:text style:HGStyleHeading5 depth:0 language:nil];
    [paste append:text style:HGStyleBody depth:0 language:nil];
    [paste append:text style:HGStyleHeading3 depth:0 language:nil];
    [paste append:text style:HGStyleHeading1 depth:0 language:nil inList:YES];
    [paste append:text style:HGStyleNumbered depth:1 language:nil inList:YES];
    [paste append:text style:HGStyleQuote depth:0 language:nil];
    [paste append:text style:HGStyleHeading3 depth:0 language:nil];
    [paste append:text style:HGStyleHeading1 depth:0 language:nil];
    [paste append:[[NSAttributedString alloc] initWithString:@""] style:HGStyleBody depth:0 language:nil];
    NSArray *parents = [document(paste)[@"rows"] valueForKey:@"parent"];
    assert(([parents isEqual:@[@0, @1, @2, @1, @4, @5, @4, @1, @0, @0]]));
    assert(paste.endsWithEmptyBody);

    // Once another paragraph follows, the gap stays under the heading.
    [paste append:text style:HGStyleBody depth:1 language:nil];
    NSAttributedString *blank = [[NSAttributedString alloc] initWithString:@""];
    [paste append:blank style:HGStyleBody depth:0 language:nil];
    [paste append:blank style:HGStyleBody depth:0 language:nil];
    parents = [document(paste)[@"rows"] valueForKey:@"parent"];
    assert(([parents isEqual:@[@0, @1, @2, @1, @4, @5, @4, @1, @0, @9, @9, @0, @0]]));
}

static void testRTFParents(void) {
    NSString *source = @"{\\rtf1\\ansi\\pard\\li720 A\\par\\pard\\li1440 B\\par"
                        "\\pard\\li2160 C\\par\\pard\\li1440 D\\par\\pard\\li720 E}";
    HGFormattedPaste *paste = HGRTFPaste([source dataUsingEncoding:NSUTF8StringEncoding]);
    assert(paste.hasFormatting && [paste.plainText isEqual:@"A\nB\nC\nD\nE"]);
    assert(([[document(paste)[@"rows"] valueForKey:@"parent"] isEqual:@[@0, @1, @2, @1, @0]]));

    NSTextList *bullet = [[NSTextList alloc] initWithMarkerFormat:NSTextListMarkerDisc options:0];
    NSTextList *number = [[NSTextList alloc] initWithMarkerFormat:NSTextListMarkerDecimal options:0];
    NSMutableAttributedString *list = [NSMutableAttributedString new];
    NSMutableParagraphStyle *parent = [NSMutableParagraphStyle new];
    parent.textLists = @[bullet];
    NSMutableParagraphStyle *child = [NSMutableParagraphStyle new];
    child.textLists = @[bullet, number];
    [list appendAttributedString:[[NSAttributedString alloc] initWithString:@"\t•\tFirst\n"
        attributes:@{NSParagraphStyleAttributeName:parent}]];
    [list appendAttributedString:[[NSAttributedString alloc] initWithString:@"\t1.\tSecond"
        attributes:@{NSParagraphStyleAttributeName:child}]];
    paste = HGRTFPaste([list RTFFromRange:NSMakeRange(0, list.length) documentAttributes:@{}]);
    assert([paste.plainText isEqual:@"First\nSecond"]);
    NSArray *rows = document(paste)[@"rows"];
    assert([rows[1][@"parent"] isEqual:@1] && [rows[1][@"style"] isEqual:@(HGStyleNumbered)]);
}

static void testMarkdownFences(void) {
    NSString *text = @"# 계획\n  ```sh\n  # 설명\n  echo ok\n  ```\n## 배포";
    NSArray *rows = document(HGMarkdownPaste(text, NO))[@"rows"];
    assert(rows.count == 3 && [rows[1][@"style"] isEqual:@(HGStyleCodeBlock)]);
    assert([rows[1][@"text"] isEqual:@"  # 설명\n  echo ok"] && [rows[1][@"language"] isEqual:@"sh"]);
    assert([rows[1][@"parent"] isEqual:@1] && [rows[2][@"parent"] isEqual:@1]);

    text = @"# 계획\n ````md\n```\n~~~\n\n1. A\n1.1 B\n  x\n  y\n   ````` \t\n## 배포";
    rows = document(HGMarkdownPaste(text, YES))[@"rows"];
    assert(rows.count == 3 && [rows[1][@"text"] isEqual:@"```\n~~~\n\n1. A\n1.1 B\n  x\n  y"]);
    assert([rows[2][@"parent"] isEqual:@1]);
    text = @"- 서버\n  - API\n    ~~~sh\n    # 설명\n    ~~~~\n  - DB\n- 웹";
    rows = document(HGMarkdownPaste(text, NO))[@"rows"];
    assert(rows.count == 5 && [rows[2][@"style"] isEqual:@(HGStyleCodeBlock)]);
    assert(([[rows valueForKey:@"parent"] isEqual:@[@0,@1,@2,@1,@0]]));
    text = @"1. 시작\n2. 다음\n   ~~~\n1. A\n1.1 B\n  x\n  y\n   ~~~\n끝\n  정렬";
    rows = document(HGMarkdownPaste(text, NO))[@"rows"];
    assert(rows.count == 5 && [rows[0][@"style"] isEqual:@(HGStyleNumbered)]);
    assert([rows[2][@"text"] isEqual:@"1. A\n1.1 B\n  x\n  y"]);
    assert([rows[4][@"text"] isEqual:@"  정렬"] && [rows[4][@"parent"] isEqual:@0]);
    assert(!HGMarkdownPaste(@"\t~~~\n# 설명\n\t~~~", YES));
    assert(!HGMarkdownPaste(@"   ~~~~\n# 내용\n~~~", NO));
}

static HGExternalPaste *readItem(NSString *source, NSPasteboardType type, NSString *plain) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    assert([item setString:source forType:type]);
    if (plain) assert([item setString:plain forType:NSPasteboardTypeString]);
    return HGReadExternalPaste(item);
}

static void testRichFences(void) {
    for (NSString *block in @[@"~~~\n[A](file:///tmp/sample)\n~~~",
                               @"```\n[A]\\(file:///tmp/sample)\n```",
                               @"> ~~~\n> [A](file:///tmp/sample)\n> ~~~",
                               @"- ~~~\n[A]\\(file:///tmp/sample)\n~~~"]) {
        for (NSString *slash in @[@"", @"\\"]) {
            NSString *plain = [NSString stringWithFormat:@"%@\n[B]%@(file:///tmp/real)", block, slash];
            NSString *expected = [block stringByAppendingString:@"\nB"];
            NSAttributedString *text = [[NSAttributedString alloc] initWithString:plain];
            NSData *rtf = [text RTFFromRange:NSMakeRange(0, text.length) documentAttributes:@{}];
            NSString *html = [plain stringByReplacingOccurrencesOfString:@"\n" withString:@"<br>"];
            NSString *divs = [NSString stringWithFormat:@"<div>%@</div>",
                [html stringByReplacingOccurrencesOfString:@"<br>" withString:@"</div><div>"]];
            for (NSData *data in @[rtf, [html dataUsingEncoding:NSUTF8StringEncoding], [divs dataUsingEncoding:NSUTF8StringEncoding]]) {
                for (NSNumber *paired in @[@NO, @YES]) {
                    NSPasteboardItem *item = [NSPasteboardItem new];
                    assert([item setData:data forType:data == rtf ? NSPasteboardTypeRTF : NSPasteboardTypeHTML]);
                    if (paired.boolValue) assert([item setString:plain forType:NSPasteboardTypeString]);
                    HGExternalPaste *paste = HGReadExternalPaste(item);
                    assert([paste.rendered isEqual:expected] && [paste.plain isEqual:plain]);
                    assert(!paste.blockedLocalPaste && paste.needsConfirmation == (slash.length != 0));
                    assert(paste.localLinks.count == 1 && [paste.localLinks.allValues.firstObject.path isEqual:@"/tmp/real"]);
                    if (slash.length) assert([paste.preview.string isEqual:expected]);
                }
            }
        }
    }
}

static void testFailedLocalPaste(void) {
    NSString *many = [@"" stringByPaddingToLength:4097 withString:@"\n" startingAtIndex:0];
    NSString *large = [@"" stringByPaddingToLength:2 * 1024 * 1024 withString:@"x" startingAtIndex:0];
    for (NSString *prefix in @[@"\ue001", @"\ue001\n", many, large]) {
        for (NSString *token in @[@"[A](file:///tmp/sample)", @"[A]\\(file:///tmp/sample)"]) {
            NSString *plain = [prefix stringByAppendingString:token];
            HGExternalPaste *paste = readItem(plain, NSPasteboardTypeString, nil);
            assert(!paste.clip && paste.blockedLocalPaste && [paste.plain isEqual:plain]);
        }
    }
    for (NSString *text in @[@"\ue001\n[A](../sample)", @"\ue001\n~~~\n[A](file:///tmp/sample)\n~~~",
                              @"\ue001\n`[A](file:///tmp/sample)`", many, large]) {
        assert(!readItem(text, NSPasteboardTypeString, nil).blockedLocalPaste);
    }
    assert(!readItem(@"\ue001\n[A]\\(file:///tmp/sample)", @"public.markdown", nil).blockedLocalPaste);
}

static void testMixedLocalLinks(void) {
    NSString *token = @"[자료]\\(file:///tmp/private%20report.html)";
    for (NSString *tail in @[@"\\", @" <다음>", @" ~/test", @" &amp;"]) {
        NSString *source = [NSString stringWithFormat:@"[웹](https://example.org/~user) · %@%@", token, tail];
        HGExternalPaste *paste = readItem(source, NSPasteboardTypeString, nil);
        assert(paste.needsConfirmation && paste.localLinks.count == 1);
        assert([paste.preview.string isEqual:[@"웹 · 자료" stringByAppendingString:tail]]);
        assert(![paste.clip containsString:@"private"] && [paste.plain isEqual:source]);
        NSArray *runs = decode(decode(paste.clip)[@"document"])[@"formatting"][@"1"];
        assert(runs.count == 2 && [runs[0][@"style"][@"href"] isEqual:@"https://example.org/~user"]);
        assert(([runs[1][@"range"] isEqual:@[@4, @2]]));
    }
    HGExternalPaste *regular = readItem(@"[일반](file:///tmp/a) ~/test", NSPasteboardTypeString, nil);
    assert(!regular.needsConfirmation && regular.localLinks.count == 1 && [regular.rendered isEqual:@"일반 ~/test"]);
    HGExternalPaste *explicit = readItem([token stringByAppendingString:@" <다음>"], @"public.markdown", nil);
    assert(!explicit.localLinks.count && [explicit.rendered isEqual:explicit.plain]);

    NSString *html = [NSString stringWithFormat:@"<a href='https://example.org/~user'>웹</a> · <b>%@</b>\\"
                      "<br><code>코드</code> [앱](file:///tmp/second)", token];
    NSString *plain = [NSString stringWithFormat:@"웹 · %@\\\n코드 [앱](file:///tmp/second)", token];
    for (NSNumber *hasPlain in @[@NO, @YES]) {
        HGExternalPaste *paste = readItem(html, NSPasteboardTypeHTML, hasPlain.boolValue ? plain : nil);
        assert(paste.needsConfirmation && paste.localLinks.count == 2 && [paste.plain isEqual:plain]);
        assert([paste.preview.string isEqual:@"웹 · 자료\\\n코드 앱"]);
        assert(![paste.clip containsString:@"private"] && ![paste.clip containsString:@"second"]);
        NSDictionary *runs = decode(decode(paste.clip)[@"document"])[@"formatting"];
        assert([runs[@"1"][0][@"style"][@"href"] isEqual:@"https://example.org/~user"]);
        assert([runs[@"1"][1][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
        assert(([runs[@"1"][1][@"range"] isEqual:@[@4, @2]]));
        assert([runs[@"2"][0][@"style"][@"marks"] isEqual:@(HGStyleInlineCode)]);
        assert(([runs[@"2"][1][@"range"] isEqual:@[@3, @1]]));
    }
    NSString *rtf = @"{\\rtf1\\ansi {\\field{\\*\\fldinst HYPERLINK \"https://example.org\"}{\\fldrslt Web}}"
                     " \\b [A]\\\\(file:///tmp/private)\\b0 }";
    for (NSNumber *hasPlain in @[@NO, @YES]) {
        NSString *text = @"Web [A]\\(file:///tmp/private)";
        HGExternalPaste *paste = readItem(rtf, NSPasteboardTypeRTF, hasPlain.boolValue ? text : nil);
        assert(paste.needsConfirmation && paste.localLinks.count == 1 && [paste.plain isEqual:text]);
        assert([paste.rendered isEqual:@"Web A"] && ![paste.clip containsString:@"private"]);
        NSArray *runs = decode(decode(paste.clip)[@"document"])[@"formatting"][@"1"];
        assert([runs[0][@"style"][@"href"] isEqual:@"https://example.org"]);
        assert([runs[1][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    }
}

static void testPasteLinks(void) {
    testRichFences();
    testFailedLocalPaste();
    testMixedLocalLinks();
    NSString *home = NSHomeDirectory();
    NSString *app = [home stringByAppendingString:@"/prjs/personal/r6-formatted-paste/dist/dev/dotbeam%20Dev.app"];
    NSString *html = [home stringByAppendingString:@"/.codex/visualizations/2026/12/31/"
                      "01a2cc0d-0c7b-7612-b74c-04c552a5e4d8/formatted-paste.html"];
    NSString *source = [NSString stringWithFormat:@"[개발 앱 열기](%@) · [붙여넣기 동작 시안 6종](%@)", app, html];
    NSString *escaped = [source stringByReplacingOccurrencesOfString:@"](" withString:@"]\\("];
    for (NSString *text in @[source, escaped]) {
        HGExternalPaste *paste = readItem(text, NSPasteboardTypeString, nil);
        assert(paste.needsConfirmation == [text isEqual:escaped] && [paste.plain isEqual:text]);
        assert([paste.rendered isEqual:@"개발 앱 열기 · 붙여넣기 동작 시안 6종"]);
        if (paste.needsConfirmation) {
            assert([paste.preview.string isEqual:paste.rendered]);
            for (NSUInteger i = 0; i < paste.preview.length; i++) {
                NSDictionary *attrs = [paste.preview attributesAtIndex:i effectiveRange:nil];
                BOOL expected = i < 7 || i >= 10;
                assert(!attrs[NSLinkAttributeName]);
                assert([attrs[NSForegroundColorAttributeName] isEqual:NSColor.linkColor] == expected);
                assert([attrs[NSUnderlineStyleAttributeName] boolValue] == expected);
            }
        } else {
            assert(!paste.preview);
        }
        NSArray *runs = decode(decode(paste.clip)[@"document"])[@"formatting"][@"1"];
        assert((runs.count == 2 && [runs[0][@"range"] isEqual:@[@0, @7]] && [runs[1][@"range"] isEqual:@[@10, @13]]));
        assert(paste.localLinks.count == 2 && ![paste.clip containsString:@"dotbeam%20Dev"]);
        assert([paste.localLinks[runs[0][@"style"][@"href"]].path isEqual:app.stringByRemovingPercentEncoding]);
        assert([paste.localLinks[runs[1][@"style"][@"href"]].path isEqual:html]);
        for (NSString *href in paste.localLinks) {
            assert([href hasPrefix:@"dotbeam-local:"] && [href isEqual:href.lowercaseString]);
        }
    }
    HGExternalPaste *styled = readItem([NSString stringWithFormat:@"<b>%@</b>", escaped], NSPasteboardTypeHTML, escaped);
    assert(styled.needsConfirmation && styled.localLinks.count == 2);
    styled = readItem([NSString stringWithFormat:@"<b>%@</b>", source], NSPasteboardTypeHTML, source);
    assert(!styled.needsConfirmation && styled.localLinks.count == 2 && [styled.rendered isEqual:@"개발 앱 열기 · 붙여넣기 동작 시안 6종"]);
    styled = readItem(@"{\\rtf1\\ansi \\b [A](file:///tmp/a)}", NSPasteboardTypeRTF, @"[A](file:///tmp/a)");
    assert(!styled.needsConfirmation && styled.localLinks.count == 1 && [styled.rendered isEqual:@"A"]);
    styled = readItem([NSString stringWithFormat:@"<code>%@</code>", escaped], NSPasteboardTypeHTML, escaped);
    assert(!styled.needsConfirmation && !styled.localLinks.count && [styled.rendered isEqual:escaped]);
    HGExternalPaste *explicit = readItem(escaped, @"public.markdown", escaped);
    assert(!explicit.localLinks.count && !explicit.needsConfirmation && [explicit.rendered isEqual:escaped]);
    HGExternalPaste *repeat = readItem(@"[A](file:///tmp/a) [B](file:///tmp/a)", NSPasteboardTypeString, nil);
    assert(repeat.localLinks.count == 2 && !repeat.needsConfirmation);
    HGExternalPaste *invalid = readItem(@"[A](file:///tmp/a)\n\ue001", NSPasteboardTypeString, nil);
    assert(invalid.localLinks.count == 1 && !invalid.clip);
    NSString *example = [NSString stringWithFormat:@"[웹 문서](https://example.org) · [개발 앱 열기](%@) · [설명](../guide)", app];
    HGExternalPaste *combined = readItem(example, NSPasteboardTypeString, nil);
    assert([combined.rendered isEqual:@"웹 문서 · 개발 앱 열기 · [설명](../guide)"]);
    assert(combined.localLinks.count == 1 && !combined.needsConfirmation);
    NSString *mixed = @"🌱 [웹](https://example.org) [**앱**](file:///tmp/앱%20a%2520b) [기타](mailto:a@b.org)";
    HGFormattedPaste *paste = HGMarkdownPaste(mixed, NO);
    assert([paste.plainText isEqual:@"🌱 웹 앱 [기타](mailto:a@b.org)"]);
    NSArray *runs = document(paste)[@"formatting"][@"1"];
    assert(runs.count == 2 && [runs[0][@"style"][@"href"] isEqual:@"https://example.org"]);
    assert([runs[1][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    assert([paste.localLinks[runs[1][@"style"][@"href"]].path.precomposedStringWithCanonicalMapping isEqual:@"/tmp/앱 a%20b"]);
    paste = HGMarkdownPaste(@"![그림](file:///foo) [문서](file:///tmp/a) [설명](../guide \"설명\")", NO);
    assert([paste.plainText isEqual:@"![그림](file:///foo) 문서 [설명](../guide \"설명\")"] && paste.localLinks.count == 1);
    for (NSString *bad in @[@"file://host/tmp/x", @"/Users/admin", @"file:///tmp/%ZZ", @"file:///tmp/%00",
                            @"file:///tmp/a%2Fb", @"file:///tmp/../etc", @"dotbeam-local:forged"]) {
        NSString *token = [NSString stringWithFormat:@"[x](%@)", bad];
        assert(!HGMarkdownPaste(token, NO));
        paste = HGMarkdownPaste([@"[웹](https://example.org) " stringByAppendingString:token], NO);
        assert(!paste.localLinks.count && [paste.plainText isEqual:[@"웹 " stringByAppendingString:token]]);
    }
    for (NSString *code in @[@"`[x](file:///tmp/a)`", @"`[x]\\(file:///tmp/a)`",
                             @"~~~\n[x](file:///tmp/a)\n~~~"]) {
        paste = HGMarkdownPaste(code, NO);
        assert(!paste.localLinks.count && !paste.needsConfirmation);
    }
    NSString *anchor = [NSString stringWithFormat:@"<a href='%@'>개발 <b>앱</b> 열기</a>", app];
    HGExternalPaste *rich = readItem(anchor, NSPasteboardTypeHTML, @"개발 앱 열기");
    assert(rich.needsConfirmation && rich.localLinks.count == 1 && [rich.rendered isEqual:@"개발 앱 열기"]);
    runs = decode(decode(rich.clip)[@"document"])[@"formatting"][@"1"];
    for (NSDictionary *run in runs) assert(rich.localLinks[run[@"style"][@"href"]]);
    rich = readItem([@"<base href='https://example.org'>" stringByAppendingString:anchor], NSPasteboardTypeHTML, nil);
    assert(!rich.needsConfirmation && !rich.localLinks.count);
    assert([decode(decode(rich.clip)[@"document"])[@"formatting"][@"1"][0][@"style"][@"href"]
            isEqual:[@"https://example.org" stringByAppendingString:app]]);
    rich = readItem(@"<a href='file:///tmp/test'>문서</a>", NSPasteboardTypeHTML, nil);
    assert(!rich.needsConfirmation && rich.localLinks.count == 1);
    rich = readItem(@"{\\rtf1\\ansi {\\field{\\*\\fldinst HYPERLINK \"file:///tmp/test\"}{\\fldrslt test}}}",
                    NSPasteboardTypeRTF, nil);
    assert(!rich.needsConfirmation && rich.localLinks.count == 1 && [rich.rendered isEqual:@"test"]);
    rich = readItem(@"문서", NSPasteboardTypeString, nil);
    assert([rich.plain isEqual:@"문서"] && !rich.clip && !rich.localLinks.count);
}

extern void testPasteLinkTargets(void);
void test_formatted_paste(void) {
    testPasteLinkTargets();
    testPasteLinks();
    testMarkdownFences();
    testHeadingParents();
    testRTFParents();
    NSString *input = @"# 제목\r\n- 목록\n  - [x] 완료\n  - [ ] 남음\n```Swift\n**원문**\n  코드\n```";
    HGFormattedPaste *md = HGMarkdownPaste(input, NO);
    NSArray *rows = document(md)[@"rows"];
    assert(rows.count == 5 && [rows[0][@"style"] isEqual:@(HGStyleHeading1)]);
    assert([rows[1][@"parent"] isEqual:@1] && [rows[4][@"parent"] isEqual:@1]);
    assert([rows[2][@"style"] isEqual:@(HGStyleCompleted)] && [rows[2][@"parent"] isEqual:@2]);
    assert([rows[3][@"style"] isEqual:@(HGStyleTodo)] && [rows[3][@"parent"] isEqual:@2]);
    assert([rows[4][@"style"] isEqual:@(HGStyleCodeBlock)] && [rows[4][@"language"] isEqual:@"swift"]);
    assert([rows[4][@"text"] isEqual:@"**원문**\n  코드"]);
    md = HGMarkdownPaste(@"🌱 **[자료](https://example.org)** *기울임* ~~삭제~~ `코드`", NO);
    assert([md.plainText isEqual:@"🌱 자료 기울임 삭제 코드"]);
    NSArray *runs = document(md)[@"formatting"][@"1"];
    assert(runs.count == 4 && ([runs[0][@"range"] isEqual:@[@3, @2]]));
    assert([runs[0][@"style"][@"href"] isEqual:@"https://example.org"]);
    assert([runs[0][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    assert([runs[1][@"style"][@"marks"] isEqual:@(HGStyleItalic)]);
    assert([runs[2][@"style"][@"marks"] isEqual:@(HGStyleStrikethrough)]);
    assert([runs[3][@"style"][@"marks"] isEqual:@(HGStyleInlineCode)]);
    md = HGMarkdownPaste(@"**굵게**와 *기울임*을 [링크](https://example.org)에", NO);
    assert([md.plainText isEqual:@"굵게와 기울임을 링크에"]);
    runs = document(md)[@"formatting"][@"1"];
    assert(runs.count == 3 && [runs[0][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    assert([runs[1][@"style"][@"marks"] isEqual:@(HGStyleItalic)] && ([runs[1][@"range"] isEqual:@[@4, @3]]));
    assert([runs[2][@"style"][@"href"] isEqual:@"https://example.org"]);
    assert([HGMarkdownPaste(@"이건 *강조*입니다", NO).plainText isEqual:@"이건 강조입니다"]);
    assert(!HGMarkdownPaste(@"2*3*4", NO));
    md = HGMarkdownPaste(@"a*b*c **굵게** 2*3*4 *강조*입니다", NO);
    assert([md.plainText isEqual:@"a*b*c 굵게 2*3*4 강조입니다"]);
    assert([document(md)[@"formatting"][@"1"] count] == 2);
    md = HGMarkdownPaste(@"[**자료**](https://example.org)", NO);
    NSDictionary *link = document(md)[@"formatting"][@"1"][0][@"style"];
    assert([link[@"marks"] isEqual:@(HGStyleBold)] && [link[@"href"] isEqual:@"https://example.org"]);
    md = HGMarkdownPaste(@"**강조** https://example.org/a_b?a=x&b=3", NO);
    assert([md.plainText isEqual:@"강조 https://example.org/a_b?a=x&b=3"]);
    assert([document(md)[@"formatting"][@"1"][0][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    assert(!HGMarkdownPaste(@"https://example.org/a_b?a=x&b=3", NO));
    md = HGMarkdownPaste(@"**강조** https://site.org/a_b_c?a=**b**", NO);
    assert([md.plainText isEqual:@"강조 https://site.org/a_b_c?a=**b**"]);
    assert([HGMarkdownPaste(@"- 목록", YES).plainText isEqual:@"목록"]);
    assert([HGMarkdownPaste(@"[x] 완료", NO).plainText isEqual:@"완료"]);
    assert([HGMarkdownPaste(@"1. 가\n2. 나", NO).plainText isEqual:@"가\n나"]);
    for (NSString *text in @[@"", @"- 목록", @"1. 제목", @"2 * 3 * 4", @"a*b*c", @"~foo~",
            @"<https://site.org/a*b*c>", @"https://site.org/a_b_c?a=**b**", @"![alt](image)",
            @"&amp;", @"[file](file://remote/tmp/x)", @"```swift\n**덜 닫힘**"]) {
        assert(!HGMarkdownPaste(text, NO));
    }
    assert(!HGMarkdownPaste(@"# \ue001", NO).clip);
    assert(!HGMarkdownPaste(@"# \u2028", NO).clip);
    assert(!HGMarkdownPaste([@"# X\n" stringByPaddingToLength:20000 withString:@"X\n" startingAtIndex:0], NO));
    NSData *rtf = [@"{\\rtf1\\ansi hello \\b bold\\b0\\par \\i next\\i0\\strike !}" dataUsingEncoding:NSUTF8StringEncoding];
    HGFormattedPaste *rich = HGRTFPaste(rtf);
    assert([rich.plainText isEqual:@"hello bold\nnext!"]);
    NSDictionary *formatting = document(rich)[@"formatting"];
    assert([formatting[@"1"][0][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    assert([formatting[@"2"][0][@"style"][@"marks"] isEqual:@(HGStyleItalic)]);
    assert([formatting[@"2"][1][@"style"][@"marks"] isEqual:@(HGStyleStrikethrough)]);
    rtf = [@"{\\rtf1\\ansi\\b text\\par\\par}" dataUsingEncoding:NSUTF8StringEncoding];
    rich = HGRTFPaste(rtf);
    assert([rich.plainText isEqual:@"text\n\n"] && [document(rich)[@"rows"] count] == 3);
}
