#import "PasteLinks.h"
#import "PasteboardText.h"
#import "CommandArguments.h"
#import <assert.h>

static HGExternalPaste *readTarget(NSData *data, NSPasteboardType type, NSString *plain) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    assert([item setData:data forType:type]);
    if (plain) assert([item setString:plain forType:NSPasteboardTypeString]);
    return HGReadExternalPaste(item);
}

static void testOverlappingTargets(void) {
    NSString *path = @"file:///tmp/private.html";
    for (NSString *slash in @[@"", @"\\"]) {
        NSString *plain = [NSString stringWithFormat:@"[정상](file:///tmp/ok) · [자료]%@(%@)", slash, path];
        for (NSString *anchor in @[path, @"file:///tmp/other", @"https://host.com"]) {
            for (NSString *linked in @[path, @"자료"]) {
                NSString *tag = [NSString stringWithFormat:@"<a href='%@'>%@</a>", anchor, linked];
                NSString *html = [plain stringByReplacingOccurrencesOfString:linked withString:tag];
                NSMutableAttributedString *rtf = [[NSMutableAttributedString alloc] initWithString:plain];
                [rtf addAttribute:NSLinkAttributeName value:[NSURL URLWithString:anchor] range:[plain rangeOfString:linked]];
                NSData *data = [rtf RTFFromRange:NSMakeRange(0, rtf.length) documentAttributes:@{}];
                for (NSPasteboardType type in @[NSPasteboardTypeHTML, NSPasteboardTypeRTF]) {
                    NSData *source = [type isEqual:NSPasteboardTypeHTML] ? [html dataUsingEncoding:NSUTF8StringEncoding] : data;
                    for (NSNumber *paired in @[@YES, @NO]) {
                        HGExternalPaste *paste = readTarget(source, type, paired.boolValue ? plain : nil);
                        assert([paste.plain isEqual:plain]);
                        if (![anchor isEqual:path]) {
                            assert(paste.blockedLocalPaste && !paste.clip && !paste.localLinks.count);
                            continue;
                        }
                        assert(!paste.blockedLocalPaste && paste.needsConfirmation == (slash.length != 0));
                        assert(paste.clip && ![paste.clip containsString:@"private"] && paste.localLinks.count == 2);
                        assert([paste.rendered isEqual:@"정상 · 자료"]);
                    }
                }
            }
        }
    }
}

static void testMixedTargetEncoding(void) {
    NSString *source = @"[문서]( file:///tmp/앱%20a%2520b\\(1\\) '제목' )";
    BOOL confirm = NO;
    NSString *prepared = HGPreparePasteLinks(source, NO, &confirm, [NSMutableArray array]);
    assert(!confirm && [prepared isEqual:@"[문서]( file:///tmp/%EC%95%B1%20a%2520b\\(1\\) '제목' )"]);
}

static void testEncodedHomeWithMalformedTitle(void) {
    NSString *home = [NSHomeDirectory() stringByAddingPercentEncodingWithAllowedCharacters:
        [NSCharacterSet characterSetWithCharactersInString:@"/"]];
    NSDictionary *names = @{@"개발%20앱": @"개발 앱", @"part%2520name": @"part%20name"};
    for (NSString *name in names) {
        NSString *text = [NSString stringWithFormat:@"[웹](https://example.org/) [바뀐 이름](%@/%@ (제(목))", home, name];
        HGExternalPaste *paste = readTarget([text dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
        assert([paste.rendered isEqual:@"웹 바뀐 이름"] && paste.localLinks.count == 1);
        NSString *expected = [NSHomeDirectory() stringByAppendingPathComponent:names[name]];
        NSString *actual = paste.localLinks.allValues.firstObject.path;
        assert([actual.precomposedStringWithCanonicalMapping isEqual:expected.precomposedStringWithCanonicalMapping]);
        assert(paste.clip && ![paste.clip containsString:home] && ![paste.clip containsString:NSHomeDirectory()]);
    }
}

static void testAngleTargets(void) {
    NSString *path = [NSHomeDirectory() stringByAppendingString:@"/개발 앱/dotbeam Dev.app"];
    NSString *angle = [NSString stringWithFormat:@"<%@>", path];
    NSString *encoded = [path stringByReplacingOccurrencesOfString:@" " withString:@"%20"];
    for (NSString *target in @[angle, [NSString stringWithFormat:@"  %@ \"제목\"  ", angle],
                                [NSString stringWithFormat:@" %@ '제목' ", encoded],
                                [NSString stringWithFormat:@" %@ (제목) ", angle]]) {
        for (NSString *slash in @[@"", @"\\"]) {
            NSString *text = [NSString stringWithFormat:@"[자료]%@(%@) · [웹](https://example.org/)", slash, target];
            for (NSPasteboardType type in @[NSPasteboardTypeString, @"public.markdown"]) {
                HGExternalPaste *paste = readTarget([text dataUsingEncoding:NSUTF8StringEncoding], type, nil);
                assert(!paste.blockedLocalPaste);
                if (slash.length && [type isEqual:@"public.markdown"]) {
                    assert(!paste.localLinks.count && [paste.rendered containsString:@"]\\("]);
                    continue;
                }
                assert(paste.needsConfirmation == (slash.length != 0));
                assert([paste.rendered isEqual:@"자료 · 웹"] && [paste.clip containsString:@"example.org"]);
                assert(![paste.clip containsString:@"dotbeam Dev"] && [paste.localLinks.allValues.firstObject.path.precomposedStringWithCanonicalMapping isEqual:path.precomposedStringWithCanonicalMapping]);
            }
        }
    }
    NSString *failed = [NSString stringWithFormat:@"\ue001\n[자료]( %@ \"제목\" )", angle];
    assert(readTarget([failed dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil).blockedLocalPaste);
}

static void assertCodeLink(HGExternalPaste *paste) {
    NSDictionary *clip = [NSJSONSerialization JSONObjectWithData:[paste.clip dataUsingEncoding:NSUTF8StringEncoding]
                                                         options:0 error:nil];
    NSDictionary *doc = [NSJSONSerialization JSONObjectWithData:[clip[@"document"] dataUsingEncoding:NSUTF8StringEncoding]
                                                        options:0 error:nil];
    NSDictionary *style = doc[@"formatting"][@"1"][0][@"style"];
    assert(([style[@"marks"] unsignedIntegerValue] & HGStyleInlineCode) && paste.localLinks[style[@"href"]]);
}

static void checkBalanced(NSString *source, NSString *expected, NSString *path, BOOL confirm) {
    NSData *plain = [source dataUsingEncoding:NSUTF8StringEncoding];
    NSString *html = [NSString stringWithFormat:@"<b>%@</b>", source];
    NSAttributedString *rtf = [[NSAttributedString alloc] initWithString:source
        attributes:@{NSFontAttributeName:[NSFont boldSystemFontOfSize:14]}];
    NSArray *items = @[readTarget(plain, NSPasteboardTypeString, nil),
                       readTarget([html dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeHTML, source),
                       readTarget([rtf RTFFromRange:NSMakeRange(0, rtf.length) documentAttributes:@{}], NSPasteboardTypeRTF, source)];
    for (HGExternalPaste *paste in items) {
        assert(!paste.blockedLocalPaste && paste.needsConfirmation == confirm);
        assert([paste.rendered isEqual:expected] && paste.localLinks.count == 1);
        assert([paste.localLinks.allValues.firstObject.path isEqual:path]);
        if ([expected hasPrefix:@"README.md"]) assertCodeLink(paste);
        assert(![paste.clip containsString:@"secret"] && [paste.clip containsString:@"example.org"]);
    }
}

static void testBalancedTargets(void) {
    NSString *path = [NSHomeDirectory() stringByAppendingString:@"/prjs/secret/README.md"];
    NSString *web = @" · [웹](https://example.org/~user)";
    for (NSString *slash in @[@"", @"\\"]) {
        checkBalanced([NSString stringWithFormat:@"[자료 [1]]%@(%@)%@", slash, path, web],
                      @"자료 [1] · 웹", path, slash.length != 0);
        checkBalanced([NSString stringWithFormat:@"[`README.md`]%@(file:///tmp/sub(foo(test))/Dev.app)%@", slash, web],
                      @"README.md · 웹", @"/tmp/sub(foo(test))/Dev.app", slash.length != 0);
        checkBalanced([NSString stringWithFormat:@"[자료 \\[1\\]]%@(file:///tmp/secret\\(a\\))%@", slash, web],
                      @"자료 [1] · 웹", @"/tmp/secret(a)", slash.length != 0);
        NSString *broken = [NSString stringWithFormat:@"[정상](file:///tmp/ok) · 손상]%@( <%@> )%@", slash, path, web];
        HGExternalPaste *paste = readTarget([broken dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
        assert(paste.blockedLocalPaste && !paste.clip);
        NSString *bold = [NSString stringWithFormat:@"<b>손상]%@(file:///tmp/secret)</b> · [웹](https://example.org)", slash];
        paste = readTarget([bold dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeHTML, nil);
        assert(paste.blockedLocalPaste && !paste.clip);
        NSString *code = [NSString stringWithFormat:@"`[자료 [1]]%@(%@)`", slash, path];
        paste = readTarget([code dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
        assert(!paste.blockedLocalPaste && !paste.localLinks.count);
    }
    NSString *codeLabel = @"[`README.md`](file:///tmp/secret)";
    HGExternalPaste *paste = readTarget([codeLabel dataUsingEncoding:NSUTF8StringEncoding], @"public.markdown", nil);
    assert([paste.rendered isEqual:@"README.md"] && paste.localLinks.count == 1 && !paste.blockedLocalPaste);
    assertCodeLink(paste);
    NSString *html = @"[<code>README.md</code>](file:///tmp/secret)";
    paste = readTarget([html dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeHTML, nil);
    assert([paste.rendered isEqual:@"README.md"] && paste.localLinks.count == 1 && !paste.blockedLocalPaste);
    assertCodeLink(paste);
}

static NSPasteboardItem *plainItem(NSString *text) {
    NSPasteboardItem *item = [NSPasteboardItem new];
    assert([item setString:text forType:NSPasteboardTypeString]);
    return item;
}

static void testPlainPasteGuard(void) {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    for (NSString *slash in @[@"", @"\\"]) {
        NSString *link = [NSString stringWithFormat:@"[자료]%@(file:///tmp/private)", slash];
        [board clearContents];
        assert(([board writeObjects:@[plainItem(link), plainItem(@"다음")]]));
        NSString *actual = [board stringForType:NSPasteboardTypeString];
        assert([actual isEqual:[link stringByAppendingString:@"\n다음"]]);
        HGExternalPaste *paste = HGGuardPlainPaste(board.pasteboardItems, actual);
        assert(paste.needsConfirmation && paste.localLinks.count == 1 && !paste.blockedLocalPaste);
        assert([paste.plain isEqual:actual] && ![paste.clip containsString:@"private"]);
        assert([paste.preview.string isEqual:@"자료\n다음"]);

        NSString *first = @"# 첫째\n\n  둘째  ";
        NSString *joined = [NSString stringWithFormat:@"%@\n%@\n%@", first, link, @"- 마지막"];
        paste = HGGuardPlainPaste(@[plainItem(first), plainItem(link), plainItem(@"- 마지막")], joined);
        assert(paste.needsConfirmation && [paste.rendered isEqual:@"# 첫째\n\n  둘째  \n자료\n- 마지막"]);
        paste = HGGuardPlainPaste(@[plainItem(@"~~~"), plainItem(link)], [@"~~~\n" stringByAppendingString:link]);
        assert(paste.blockedLocalPaste && !paste.clip);
        paste = HGGuardPlainPaste(@[plainItem(link), plainItem(@"다음")], @"다른 내용");
        assert(paste.blockedLocalPaste && !paste.clip);

        NSString *start = [NSString stringWithFormat:@"[자료]%@(", slash];
        NSString *end = @"file:///tmp/private)";
        paste = HGGuardPlainPaste(@[plainItem(start), plainItem(end)], [NSString stringWithFormat:@"%@\n%@", start, end]);
        assert(paste.blockedLocalPaste && !paste.clip);
        NSPasteboardItem *internal = plainItem(link);
        assert([internal setString:@"bad" forType:@"com.opqrapp.pado.rich-text"]);
        assert(HGGuardPlainPaste(@[internal], link).blockedLocalPaste);
    }
    [board releaseGlobally];
    assert(!HGGuardPlainPaste(@[plainItem(@"A"), plainItem(@"B")], @"A\nB"));
    NSString *escaped = @"[자료]\\(file:///tmp/private)";
    NSPasteboardItem *markdown = plainItem(escaped);
    assert([markdown setString:escaped forType:@"public.markdown"]);
    assert(!HGGuardPlainPaste(@[markdown], escaped));
    NSString *code = @"~~~\n[자료](file:///tmp/private)\n~~~";
    assert(!HGGuardPlainPaste(@[plainItem(code)], code));
    NSPasteboardItem *file = plainItem(@"file:///tmp/private");
    assert([file setString:@"file:///tmp/private" forType:NSPasteboardTypeFileURL]);
    assert(!HGGuardPlainPaste(@[file], @"file:///tmp/private"));
}

static void checkMultilineRich(NSString *text, NSString *expected) {
    NSString *html = [[text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                      stringByReplacingOccurrencesOfString:@"\n" withString:@"<br>"];
    NSAttributedString *source = [[NSAttributedString alloc] initWithString:text];
    NSData *rtf = [source RTFFromRange:NSMakeRange(0, source.length) documentAttributes:@{}];
    for (NSNumber *paired in @[@YES, @NO]) {
        NSString *plain = paired.boolValue ? text : nil;
        for (HGExternalPaste *paste in @[readTarget(rtf, NSPasteboardTypeRTF, plain),
               readTarget([html dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeHTML, plain)]) {
            if (paste.blockedLocalPaste) {
                assert(!paste.clip && !paste.localLinks.count && paste.plain.length);
            } else {
                assert([paste.rendered isEqual:expected] && paste.localLinks.count == 1);
                assert([paste.localLinks.allValues.firstObject.path isEqual:@"/tmp/b"]);
            }
        }
    }
}

static void testMultilineTargets(void) {
    NSString *outline = @"# 제목\n- 항목\n  - [자료](\nfile:///tmp/private.html)\n## 다음\n**내용**";
    HGExternalPaste *structured = readTarget([outline dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
    assert([structured.rendered isEqual:@"제목\n항목\n자료\n다음\n내용"] && structured.localLinks.count == 1);
    NSDictionary *clip = [NSJSONSerialization JSONObjectWithData:[structured.clip dataUsingEncoding:NSUTF8StringEncoding]
                                                         options:0 error:nil];
    NSDictionary *doc = [NSJSONSerialization JSONObjectWithData:[clip[@"document"] dataUsingEncoding:NSUTF8StringEncoding]
                                                        options:0 error:nil];
    NSArray *rows = doc[@"rows"];
    assert([rows[0][@"style"] isEqual:@(HGStyleHeading1)] && [rows[3][@"style"] isEqual:@(HGStyleHeading2)]);
    assert([rows[2][@"parent"] isEqual:rows[1][@"id"]]);
    assert([doc[@"formatting"][@"5"][0][@"style"][@"marks"] isEqual:@(HGStyleBold)]);
    NSString *coded = @"`example\n[자료](file:///tmp/example)`";
    NSString *actual = @"[링크](file:///tmp/private)";
    assert(HGGuardPlainPaste(@[plainItem(coded), plainItem(actual)],
        [NSString stringWithFormat:@"%@\n%@", coded, actual]).blockedLocalPaste);
    NSString *opening = @"`example";
    NSString *closing = @"[예시](file:///tmp/example)` · [실제](file:///tmp/private)";
    assert(HGGuardPlainPaste(@[plainItem(opening), plainItem(closing)],
        [NSString stringWithFormat:@"%@\n%@", opening, closing]).blockedLocalPaste);
    NSString *longText = [[@"`example\n\n" stringByAppendingString:actual] stringByAppendingString:@"\n\n`"];
    longText = [longText stringByPaddingToLength:2 * 1024 * 1024 + 1 withString:@"x" startingAtIndex:0];
    assert(readTarget([longText dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil).blockedLocalPaste);
    NSString *malformed = @"[웹](https://example.org/) · 깨짐](\n file:///tmp/private)";
    assert(readTarget([malformed dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil).blockedLocalPaste);
    NSString *unclosed = @"`open\n[실제](file:///tmp/b)";
    assert(readTarget([unclosed dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil).localLinks.count == 1);
    NSString *home = [NSHomeDirectory() stringByAppendingString:@"/prjs/private"];
    for (NSString *newline in @[@"\n", @"\r\n"]) {
        for (NSString *slash in @[@"", @"\\"]) {
            NSString *split = [NSString stringWithFormat:@"[자료]%@(%@  <%@> \"제목\")", slash, newline, home];
            NSString *pair = [@"[앱](file:///tmp/app) · " stringByAppendingString:split];
            for (NSString *text in @[split, pair]) {
                for (NSPasteboardType type in @[NSPasteboardTypeString, @"public.markdown"]) {
                    HGExternalPaste *paste = readTarget([text dataUsingEncoding:NSUTF8StringEncoding], type, nil);
                    assert(!paste.blockedLocalPaste && [paste.plain isEqual:text]);
                    if (slash.length && [type isEqual:@"public.markdown"]) {
                        assert(!paste.needsConfirmation && [paste.rendered containsString:@"]\\(\n"]);
                        assert(paste.localLinks.count == (text == pair ? 1 : 0));
                    } else {
                        assert(paste.needsConfirmation == (slash.length != 0));
                        assert([paste.rendered isEqual:text == pair ? @"앱 · 자료" : @"자료"]);
                        assert(paste.localLinks.count == (text == pair ? 2 : 1));
                        assert(![paste.clip containsString:@"private"]);
                    }
                }
            }
            NSString *rich = [NSString stringWithFormat:@"[정상](file:///tmp/b) · [자료]%@(%@file:///tmp/private.html)", slash, newline];
            checkMultilineRich(rich, nil);
            NSString *code = [NSString stringWithFormat:@"`example%@나 [자료]%@(file:///tmp/private)` · [정상](file:///tmp/b)", newline, slash];
            NSString *expected = [NSString stringWithFormat:@"`example\n나 [자료]%@(file:///tmp/private)` · 정상", slash];
            for (NSPasteboardType type in @[NSPasteboardTypeString, @"public.markdown"]) {
                HGExternalPaste *paste = readTarget([code dataUsingEncoding:NSUTF8StringEncoding], type, nil);
                assert(paste.localLinks.count == 1 && !paste.needsConfirmation && [paste.rendered isEqual:expected]);
            }
            checkMultilineRich(code, expected);
            NSString *large = [[@"" stringByPaddingToLength:2 * 1024 * 1024 withString:@"x" startingAtIndex:0] stringByAppendingString:split];
            assert(readTarget([large dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil).blockedLocalPaste);
            assert(HGGuardPlainPaste(@[plainItem(pair), plainItem(@"끝")], [pair stringByAppendingString:@"\n끝"]).blockedLocalPaste);
        }
    }
    for (NSString *breakText in @[@"\n\n", @"\n~~~\ncode\n~~~\n"]) {
        NSString *text = [NSString stringWithFormat:@"`open%@[자료](file:///tmp/private)`", breakText];
        HGExternalPaste *paste = readTarget([text dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
        assert(paste.localLinks.count == 1 && !paste.blockedLocalPaste);
    }
}

static void testWebTargets(void) {
    for (NSString *url in @[@"http://[::1]:80", @"https://example.org/주소?q=hello%20world",
                            @"https://봄.한국", @"https://example.org:65535/문서"]) {
        assert(HGPasteWebLink(url));
        NSString *source = [NSString stringWithFormat:@"[자료](file:///tmp/secret) · [웹](%@)", url];
        HGExternalPaste *paste = readTarget([source dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
        assert([paste.rendered isEqual:@"자료 · 웹"] && paste.localLinks.count == 1 && !paste.blockedLocalPaste);
    }
    for (NSString *url in @[@"https://", @"https://user@host", @"http://[]", @"https://host:0",
            @"https://host:", @"http://a/한 글", @"http://a/%", @"https://a:65536", @"https://a%20b",
            @"https://a%09b", @"https://a%5cb", @"http:///a", @"https://a\\b", @"https://a/%gg",
            @"https://a:99999999999999999999999999999999", @"http://[::1]:", @"https://a%00b",
            @"https://a%41b", @"https://a|b", @"https://a<b", @"https://a>b", @"https://a[b]",
            [@"https://a/" stringByPaddingToLength:690 withString:@"봄" startingAtIndex:0]]) {
        assert(!HGPasteWebLink(url));
    }
    for (NSString *url in @[@"https://example.org:", @"https://example.org/100%", @"https://a%20b", @"https://a/%gg", @"https://a%41b", @"https://a|b"]) {
        for (NSString *tail in @[@"", @" ~/data"]) {
            NSString *token = [NSString stringWithFormat:@"[추가](%@)%@", url, tail];
            NSString *source = [@"[자료](file:///tmp/secret) · [웹](https://example.org/) · " stringByAppendingString:token];
            HGExternalPaste *paste = readTarget([source dataUsingEncoding:NSUTF8StringEncoding], NSPasteboardTypeString, nil);
            assert([paste.rendered isEqual:[@"자료 · 웹 · " stringByAppendingString:token]]);
            assert(paste.clip && ![paste.clip containsString:@"secret"] && paste.localLinks.count == 1);
        }
    }
}

void testPasteLinkTargets(void) {
    testWebTargets();
    testMultilineTargets();
    testPlainPasteGuard();
    testBalancedTargets();
    testOverlappingTargets();
    testMixedTargetEncoding();
    testEncodedHomeWithMalformedTitle();
    testAngleTargets();
}
