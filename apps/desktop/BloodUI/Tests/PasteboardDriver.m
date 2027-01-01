#import "PasteboardText.h"
#import "LocalLinksStore.h"
#import "CommandArguments.h"
#import "CommandQueries.h"
#import "outline.h"
#import <assert.h>

static NSDictionary *decode(NSString *json) {
    assert(json.length);
    return [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
}

static NSString *readText(uint64_t app, HGTextKey key) {
    uint8_t data[4096];
    size_t size = hg_text(app, key, data, sizeof(data));
    assert(size <= sizeof(data));
    return [[NSString alloc] initWithBytes:data length:size encoding:NSUTF8StringEncoding];
}

static BOOL sendPasteAction(uint64_t app, HGAction action, NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    bool ok = hg_action(app, action, 0, 0, UINT64_MAX, 0, 0, 0, data.bytes, data.length);
    assert(!blood_last_trap_code());
    return ok;
}

static NSString *richItem(NSPasteboardType type, NSString *source, NSString *plain) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    assert([item setString:source forType:type]);
    if (plain) assert([item setString:plain forType:NSPasteboardTypeString]);
    NSString *fallback = nil;
    return HGExternalClip(item, &fallback);
}

static void testParagraphBoundary(uint64_t app) {
    NSString *initial = richItem(NSPasteboardTypeHTML, @"<p>A</p><ul><li><h2>B</h2><ul><li>C</li></ul></li></ul>", nil);
    assert(sendPasteAction(app, HGPasteRich, initial));
    assert([readText(app, HGTextBody) isEqual:@"A\nB\nC"]);
    NSArray *before = decode(readText(app, HGTextDocumentData))[@"rows"];
    assert([before[1][@"style"] isEqual:@(HGStyleHeading2)] && [before[2][@"parent"] isEqual:before[1][@"id"]]);
    for (NSString *clip in @[richItem(NSPasteboardTypeHTML, @"<strong>H</strong><br>", @"H\n"),
                             richItem(NSPasteboardTypeHTML, @"<p><strong>H</strong></p>", @"H\r\n"),
                             richItem(NSPasteboardTypeRTF, @"{\\rtf1\\ansi \\b H}", @"H\n")]) {
        assert(hg_action(app, HGSelect, 0, 2, UINT64_MAX, 0, 0, 0, NULL, 0));
        assert(sendPasteAction(app, HGPasteRich, clip));
        assert([readText(app, HGTextBody) isEqual:@"H\nB\nC"] && hg_query(app, HGSelectionStart) == 2);
        NSArray *after = decode(readText(app, HGTextDocumentData))[@"rows"];
        assert([before[1] isEqual:after[1]] && [before[2] isEqual:after[2]]);
        assert(sendPasteAction(app, HGUndo, @"") && [readText(app, HGTextBody) isEqual:@"A\nB\nC"]);
    }
    assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);

    NSString *clip = richItem(NSPasteboardTypeHTML, @"<h1>H<br><br></h1>", nil);
    NSArray *rows = decode(decode(clip)[@"document"])[@"rows"];
    assert(rows.count == 3 && [rows[2][@"style"] isEqual:@(HGStyleBody)] && [rows[2][@"text"] isEqual:@""]);
    assert(!richItem(NSPasteboardTypeHTML, @"<b>H</b><br>", @"H"));
    assert(!richItem(NSPasteboardTypeHTML, @"<b>H</b>", @"H\n "));
    assert(!richItem(NSPasteboardTypeHTML, @"<pre>H\n\n</pre>", @"H\n"));
    NSString *large = [@"H" stringByPaddingToLength:4097 withString:@"\n" startingAtIndex:0];
    assert(!richItem(NSPasteboardTypeHTML, @"<b>H</b>", large));
}

// Use the same actions as the outline menu. Moving a folded section has to
// carry every descendant, including the nested list, with the same row IDs.
static void testOutlineActions(uint64_t app) {
    NSString *source = @"# 프로젝트 계획\n프로젝트의 목표를 설명한다.\n\n"
                        "## 개발\n개발 환경을 준비한다.\n- 서버 구축\n  - 데이터베이스 설정\n  - API 구현\n"
                        "- 클라이언트 개발\n\n## 배포\n금요일에 배포한다.";
    NSString *clip = richItem(NSPasteboardTypeString, source, nil);
    assert(sendPasteAction(app, HGPasteRich, clip));
    NSString *title = @"프로젝트 계획\n프로젝트의 목표를 설명한다.\n";
    NSString *release = @"배포\n금요일에 배포한다.";
    NSString *development = @"개발\n개발 환경을 준비한다.\n서버 구축\n데이터베이스 설정\nAPI 구현\n클라이언트 개발";
    NSString *original = [NSString stringWithFormat:@"%@%@\n%@", title, development, release];
    assert([readText(app, HGTextBody) isEqual:original]);
    NSArray *rows = decode(readText(app, HGTextDocumentData))[@"rows"];
    NSArray *parents = @[@0, @1, @1, @3, @3, @5, @5, @3, @1, @9];
    assert(rows.count == parents.count);
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSUInteger parent = [parents[i] unsignedIntegerValue];
        assert([rows[i][@"parent"] isEqual:parent ? rows[parent - 1][@"id"] : @0]);
    }
    assert(hg_action(app, HGSelect, title.length, 0, UINT64_MAX, 0, 0, 0, NULL, 0));
    assert(hg_action(app, HGFold, HGFoldCurrent, 0, UINT64_MAX, 0, 0, 0, NULL, 0));
    NSString *folded = [NSString stringWithFormat:@"%@개발\n%@", title, release];
    assert([readText(app, HGTextBody) isEqual:folded]);
    // Escape selects the entire branch. The text cursor moves by visible rows.
    assert(sendPasteAction(app, HGCancel, @"") && hg_query(app, HGBranchMode));
    assert(hg_action(app, HGEditRow, HGRowMoveDown, 0, UINT64_MAX, 0, 0, 0, NULL, 0));
    NSString *moved = [NSString stringWithFormat:@"%@%@\n개발", title, release];
    assert([readText(app, HGTextBody) isEqual:moved]);
    assert(hg_action(app, HGFold, HGUnfoldCurrent, 0, UINT64_MAX, 0, 0, 0, NULL, 0));
    NSString *expanded = [NSString stringWithFormat:@"%@%@\n%@", title, release, development];
    assert([readText(app, HGTextBody) isEqual:expanded]);
    NSArray *after = decode(readText(app, HGTextDocumentData))[@"rows"];
    assert([[after subarrayWithRange:NSMakeRange(4, 6)] isEqual:[rows subarrayWithRange:NSMakeRange(2, 6)]]);
    assert(sendPasteAction(app, HGCancel, @"") && !hg_query(app, HGBranchMode));
    assert(sendPasteAction(app, HGUndo, @""));
    assert([decode(readText(app, HGTextDocumentData))[@"rows"] isEqual:rows]);
    assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);
}

static void testOutlineSources(void) {
    NSString *html = @"<h1>계획</h1><ol><li><h2>서버</h2><ul><li>API</li></ul></li><li>앱</li></ol>"
                      "<p>본문</p><h3>일정</h3><pre># 원문\n\n코드</pre><h2>배포</h2>";
    NSString *plain = @"계획\n\n1. 서버\n  • API\n2. 앱\n본문\n일정\n# 원문\n\n코드\n배포";
    NSString *clip = richItem(NSPasteboardTypeHTML, html, plain);
    NSArray *rows = decode(decode(clip)[@"document"])[@"rows"];
    assert(([[rows valueForKey:@"parent"] isEqual:@[@0, @1, @2, @1, @1, @1, @6, @1]]));
    assert([rows[1][@"style"] isEqual:@(HGStyleHeading2)]);
    assert([rows[6][@"style"] isEqual:@(HGStyleCodeBlock)]);
    html = @"<h1>계획</h1><p>앞<br><br>뒤</p>";
    clip = richItem(NSPasteboardTypeHTML, html, @"계획\n앞\n\n뒤\n");
    rows = decode(decode(clip)[@"document"])[@"rows"];
    assert(([[rows valueForKey:@"parent"] isEqual:@[@0, @1, @1, @1, @0]]));

    NSDictionary *examples = @{
        @"1. 개발\n1.1 서버\n**설명**\n1.1.1 인증\n1.2 앱\n2. 배포": @[@0, @1, @2, @2, @1, @0],
        @"계획\n===\n\n개발\n---\n본문\n배포\n---\n결과": @[@0, @1, @2, @1, @4],
        @"# 계획\n본문\n  - 서버\n    - API\n  - 앱": @[@0, @1, @1, @3, @1],
        @"1. A\n2. B\n1.1 C": @[@0, @0, @0],
        @"계획\n  개발\n    서버\n  배포": @[@0, @1, @2, @1],
        @"• 개발\n  ◦ 서버\n  ◦ 앱\n• 배포": @[@0, @1, @1, @0],
        @"# 일정\n2026. 1. 1.\n2027. 1. 1.": @[@0, @1, @1],
        @"# 계획\n\n- 서버\n\n  - API\n\n```\n1. A\n1.1 B\n\n끝\n```\n": @[@0, @1, @2, @1, @0],
    };
    for (NSString *source in examples) {
        clip = richItem(NSPasteboardTypeString, source, nil);
        rows = decode(decode(clip)[@"document"])[@"rows"];
        assert([[rows valueForKey:@"parent"] isEqual:examples[source]]);
        if ([source hasPrefix:@"# 일정"]) assert([rows[1][@"text"] isEqual:@"2026. 1. 1."]);
        if ([source hasPrefix:@"1. 개발"]) {
            assert([rows[0][@"text"] isEqual:@"1. 개발"] && [rows[0][@"style"] isEqual:@(HGStyleBody)]);
            assert([rows[1][@"text"] isEqual:@"1.1 서버"]);
        }
    }
    assert(!richItem(NSPasteboardTypeString, @"2026. 1. 1.\n2027. 1. 1.", nil));
    assert(!richItem(NSPasteboardTypeString, @"메모\n  애매한 공백", nil));
}

static void testLocalLinkPreview(uint64_t app) {
    NSString *path = @"file:///tmp/private%20report.html";
    NSString *candidate = [NSString stringWithFormat:@"[자료]\\(%@)", path];
    NSString *web = @"https://example.org/~user";
    NSString *source = [NSString stringWithFormat:@"[웹](%@) · %@\\", web, candidate];
    NSString *html = [NSString stringWithFormat:@"<a href='%@'>웹</a> · %@\\", web, candidate];
    for (NSString *type in @[NSPasteboardTypeString, NSPasteboardTypeHTML]) {
        NSPasteboardItem *item = [NSPasteboardItem new];
        if ([type isEqual:NSPasteboardTypeHTML]) {
            source = [NSString stringWithFormat:@"웹 · %@\\", candidate];
            assert([item setString:html forType:type]);
        }
        assert([item setString:source forType:NSPasteboardTypeString]);
        NSString *before = readText(app, HGTextPasteTarget);
        HGExternalPaste *paste = HGReadExternalPaste(item);
        assert(paste.needsConfirmation && paste.localLinks.count == 1);
        assert([paste.preview.string isEqual:@"웹 · 자료\\"] && [paste.plain isEqual:source]);
        assert([readText(app, HGTextPasteTarget) isEqual:before] && !readText(app, HGTextBody).length);
        assert(HGSaveLocalLinks(paste.localLinks) && sendPasteAction(app, HGPasteRich, paste.clip));
        assert([readText(app, HGTextBody) isEqual:paste.preview.string]);
        NSString *data = readText(app, HGTextDocumentData);
        assert([data containsString:@"dotbeam-local:"] && ![data containsString:@"private"]);
        NSArray *runs = [decode(data)[@"formatting"] allValues].firstObject;
        assert(runs.count == 2 && [runs[0][@"style"][@"href"] isEqual:web]);
        assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);
    }
}

static void testUnsupportedWebTarget(uint64_t app) {
    for (NSString *suffix in @[@"[추가](https://example.org:)", @"[추가](https://example.org/100%) ~/data"]) {
        NSString *source = [@"[자료](file:///tmp/secret) · [웹](https://example.org/) · " stringByAppendingString:suffix];
        NSPasteboardItem *item = [NSPasteboardItem new];
        assert([item setString:source forType:NSPasteboardTypeString]);
        HGExternalPaste *paste = HGReadExternalPaste(item);
        assert(paste.localLinks.count == 1 && HGSaveLocalLinks(paste.localLinks));
        assert(sendPasteAction(app, HGPaste, @"기존 선택") && sendPasteAction(app, HGSelectAll, @""));
        assert(sendPasteAction(app, HGPasteRich, paste.clip));
        assert([readText(app, HGTextBody) isEqual:[@"자료 · 웹 · " stringByAppendingString:suffix]]);
        NSString *data = readText(app, HGTextDocumentData);
        NSArray *runs = [decode(data)[@"formatting"] allValues].firstObject;
        assert(![data containsString:@"secret"] && runs.count == 2);
        assert(paste.localLinks[runs[0][@"style"][@"href"]] && [runs[1][@"style"][@"href"] isEqual:@"https://example.org/"]);
        assert(([runs[0][@"range"] isEqual:@[@0, @2]] && [runs[1][@"range"] isEqual:@[@5, @1]]));
        assert(sendPasteAction(app, HGUndo, @"") && [readText(app, HGTextSelection) isEqual:@"기존 선택"]);
        assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);
    }
}

static void testLocalLinkActions(uint64_t app) {
    NSString *home = [NSHomeDirectory() stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSString *source = [NSString stringWithFormat:
        @"[개발 앱 열기](%@/dist/dev/dotbeam%%20Dev.app) · [붙여넣기 동작 시안 6종](%@/formatted-paste.html)", home, home];
    NSPasteboardItem *item = [NSPasteboardItem new];
    assert([item setString:source forType:NSPasteboardTypeString]);
    HGExternalPaste *paste = HGReadExternalPaste(item);
    assert(!paste.needsConfirmation && paste.localLinks.count == 2);
    NSURL *directory = [NSFileManager.defaultManager.temporaryDirectory.URLByResolvingSymlinksInPath
        URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    HGSetTestLocalLinkDirectory(directory);
    testLocalLinkPreview(app);
    testUnsupportedWebTarget(app);
    assert(HGSaveLocalLinks(paste.localLinks));
    assert(sendPasteAction(app, HGPaste, @"기존 개발 자료") && sendPasteAction(app, HGSelectAll, @""));
    NSString *target = readText(app, HGTextPasteTarget);
    assert(target.length && !hg_query(app, HGCodeSelection));
    assert(sendPasteAction(app, HGPasteRich, paste.clip));
    NSString *labels = @"개발 앱 열기 · 붙여넣기 동작 시안 6종";
    assert([readText(app, HGTextBody) isEqual:labels] && hg_query(app, HGSelectionStart) == labels.length);
    assert(![target isEqual:readText(app, HGTextPasteTarget)]);
    NSString *document = readText(app, HGTextDocumentData);
    assert(![document containsString:@"Dev.app"] && ![document containsString:@"formatted-paste.html"]);
    NSDictionary *formatting = decode(document)[@"formatting"];
    NSArray *runs = formatting.allValues.firstObject;
    assert(formatting.count == 1 && runs.count == 2);
    assert(([runs[0][@"range"] isEqual:@[@0, @7]] && [runs[1][@"range"] isEqual:@[@10, @13]]));
    for (NSDictionary *run in runs) {
        NSString *href = run[@"style"][@"href"];
        NSURL *url = nil;
        assert(HGReadLocalLink(href, &url) && url && [url isEqual:paste.localLinks[href]]);
    }
    assert(sendPasteAction(app, HGPaste, @"!"));
    assert([decode(readText(app, HGTextDocumentData))[@"formatting"] isEqual:formatting]);
    assert(sendPasteAction(app, HGUndo, @"") && [readText(app, HGTextBody) isEqual:labels]);
    assert(sendPasteAction(app, HGUndo, @"") && [readText(app, HGTextSelection) isEqual:@"기존 개발 자료"]);
    assert(sendPasteAction(app, HGRedo, @"") && sendPasteAction(app, HGSelectAll, @""));
    assert([readText(app, HGTextSelection) isEqual:labels]);
    NSString *internal = readText(app, HGTextRichSelection);
    assert([readText(app, HGTextMarkdownSelection) isEqual:labels]);
    assert([internal containsString:@"dotbeam-local:"] && ![internal containsString:@"Dev.app"]);
    assert(sendPasteAction(app, HGUndo, @"") && sendPasteAction(app, HGUndo, @""));
    assert(!readText(app, HGTextBody).length);
    HGSetTestLocalLinkDirectory(nil);
    assert([NSFileManager.defaultManager removeItemAtURL:directory error:nil]);
}

// Isolated items never touch the user's pasteboard. Exercise the native
// conversion and the same Blood command used by the Edit menu.
void test_pasteboard_text(uint64_t app) {
    testLocalLinkActions(app);
    testOutlineSources();
    testOutlineActions(app);
    testParagraphBoundary(app);
    assert(!readText(app, HGTextBody).length);
    NSPasteboardItem *item = [NSPasteboardItem new];
    NSString *html = @"<meta charset=utf-8><h2>제목</h2><p>🌱 <strong><a href='https://example.org'>자료</a></strong>"
                      " <em>확인</em></p><script>skip</script><ol><li>순서<ul><li><code>값</code></li></ul></li></ol>";
    assert([item setData:[html dataUsingEncoding:NSUTF8StringEncoding] forType:NSPasteboardTypeHTML]);
    NSString *plain = nil;
    NSString *clip = HGExternalClip(item, &plain);
    assert(HGHasFormattedText(item.types));
    assert([plain isEqual:@"제목\n🌱 자료 확인\n순서\n값"]);
    assert(sendPasteAction(app, HGPasteRich, clip));
    assert([readText(app, HGTextBody) isEqual:plain] && hg_query(app, HGSelectionStart) == plain.length);
    NSDictionary *doc = decode(readText(app, HGTextDocumentData));
    NSArray *rows = doc[@"rows"];
    assert(rows.count == 4 && [rows[0][@"style"] isEqual:@(HGStyleHeading2)]);
    assert([rows[2][@"style"] isEqual:@(HGStyleNumbered)] && [rows[3][@"parent"] isEqual:rows[2][@"id"]]);
    NSArray *runs = doc[@"formatting"][[rows[1][@"id"] stringValue]];
    assert(runs.count == 2 && ([runs[0][@"range"] isEqual:@[@3, @2]]));
    assert([runs[0][@"style"][@"marks"] isEqual:@(HGStyleBold)] && [runs[0][@"style"][@"href"] isEqual:@"https://example.org"]);
    assert([runs[1][@"style"][@"marks"] isEqual:@(HGStyleItalic)]);
    assert(sendPasteAction(app, HGSelectAll, @"") && sendPasteAction(app, HGCopy, @""));
    NSString *source = @"## 제목\n- 🌱 [**자료**](https://example.org) *확인*\n1. 순서\n   - `값`";
    assert([readText(app, HGTextSelection) isEqual:plain]);
    assert([readText(app, HGTextMarkdownSelection) isEqual:source]);
    assert([readText(app, HGTextMarkdownRows) isEqual:source]);
    NSString *rich = readText(app, HGTextRichSelection);
    NSPasteboardItem *copy = HGCopiedTextItem(plain, rich, source);
    assert([[copy stringForType:NSPasteboardTypeString] isEqual:source]);
    assert([[copy stringForType:@"net.daringfireball.markdown"] isEqual:source]);
    assert(rich.length && [[copy stringForType:HGOutlineType] isEqual:rich]);
    assert([HGOutlinePlainText(@[copy]) isEqual:plain]);
    assert(!HGOutlinePlainText(@[copy, item]) && !HGOutlinePlainText(@[item]));
    assert(!HGHasFormattedText(HGCopiedTextItem(plain, rich, nil).types));
    NSString *tabbed = readText(app, HGTextPlainRows);
    assert([tabbed isEqual:@"제목\n\t🌱 자료 확인\n\t순서\n\t\t값"]);
    NSPasteboardItem *rowCopy = HGCopiedTextItem(tabbed, readText(app, HGTextRichRows), source);
    NSString *rowText = HGOutlinePlainText(@[rowCopy]);
    assert([rowText isEqual:tabbed] && !HGGuardPlainPaste(@[rowCopy], rowText));
    assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);
    assert(sendPasteAction(app, HGPasteRows, rowText));
    assert([readText(app, HGTextBody) isEqual:plain]);
    rows = decode(readText(app, HGTextDocumentData))[@"rows"];
    assert(rows.count == 4 && [rows[3][@"parent"] isEqual:rows[2][@"id"]]);
    assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);

    assert([item setString:@"제목 🌱 자료 확인 순서 값" forType:NSPasteboardTypeString]);
    assert(!HGExternalClip(item, &plain));
    assert([item setString:@"다른 원문" forType:NSPasteboardTypeString]);
    assert(!HGExternalClip(item, &plain) && [plain isEqual:@"다른 원문"]);
    assert([item setString:@"제목\n\n🌱 자료 확인\n1. 순서\n  • 값" forType:NSPasteboardTypeString]);
    assert(HGExternalClip(item, &plain));
    assert([item setString:@"- 명시적 목록" forType:@"net.daringfireball.markdown"]);
    assert([decode(decode(HGExternalClip(item, &plain))[@"document"])[@"rows"][0][@"text"] isEqual:@"명시적 목록"]);

    item = [NSPasteboardItem new];
    NSString *css = @"<span style='font-weight: 700; font-style: italic; text-decoration: line-through'>한글</span>";
    assert([item setString:css forType:NSPasteboardTypeHTML]);
    doc = decode(decode(HGExternalClip(item, &plain))[@"document"]);
    HGInlineStyleMask expected = HGStyleBold | HGStyleItalic | HGStyleStrikethrough;
    assert([doc[@"formatting"][@"1"][0][@"style"][@"marks"] isEqual:@(expected)]);
    item = [NSPasteboardItem new];
    assert([item setString:@"{\\rtf1\\ansi \\b RTF}" forType:NSPasteboardTypeRTF]);
    clip = HGExternalClip(item, &plain);
    assert([plain isEqual:@"RTF"] && sendPasteAction(app, HGPasteRich, clip));
    assert([readText(app, HGTextBody) isEqual:@"RTF"] && sendPasteAction(app, HGUndo, @""));

    item = [NSPasteboardItem new];
    assert([item setString:@"**자료**" forType:NSPasteboardTypeString]);
    clip = HGExternalClip(item, &plain);
    assert([plain isEqual:@"**자료**"] && clip.length);
    assert(hg_action(app, HGMark, 1, 0, UINT64_MAX, 0, 0, 0, (const uint8_t *)"한", 3));
    assert(sendPasteAction(app, HGPasteRich, clip) && [readText(app, HGTextBody) isEqual:@"한자료"]);
    assert(sendPasteAction(app, HGUndo, @"") && [readText(app, HGTextBody) isEqual:@"한"]);
    assert(sendPasteAction(app, HGUndo, @"") && !readText(app, HGTextBody).length);
    assert(hg_action(app, HGSetStyle, HGStyleCodeBlock, 0, 0, 0, 0, 0, NULL, 0));
    assert(hg_query(app, HGCodeSelection));
    assert(!sendPasteAction(app, HGPasteRich, clip));
    assert(sendPasteAction(app, HGPaste, plain) && [readText(app, HGTextBody) isEqual:plain]);
    assert(sendPasteAction(app, HGUndo, @"") && sendPasteAction(app, HGUndo, @""));
    assert(!readText(app, HGTextBody).length);
}
