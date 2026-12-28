import Foundation

func checkWebLinkDetection() {
    func expect(_ text: String, _ parts: [String], excluding runs: [InlineRun] = [], line: UInt = #line) {
        let source = text as NSString
        let expected = parts.map { part -> DetectedWebLink in
            let range = source.range(of: part)
            precondition(range.location != NSNotFound, line: line)
            let value = part.lowercased().hasPrefix("www.") ? "https://" + part : part
            return DetectedWebLink(range: range, href: URL(string: value)!.absoluteString)
        }
        let links = DetectedWebLink.detect(in: text, excluding: runs)
        precondition(links == expected, "Web links in \(text) were \(links)", line: line)
    }

    precondition(!DetectedWebLink.mayContainLink("문장에 마침표가 있습니다."))
    expect("https://example.com", ["https://example.com"])
    expect("https://example.com/a", ["https://example.com/a"])
    expect("www.a.co", ["www.a.co"])
    expect("wWw.한글.com/검색", ["wWw.한글.com/검색"])
    expect("https://예시.한국/주소", ["https://예시.한국/주소"])
    expect("https://a.com/p?q=a,b,www.b.org;http://c.net", ["https://a.com/p?q=a,b", "www.b.org", "http://c.net"])
    expect("👩🏽‍💻 참고 (Https://example.com/a(b(c))). 다음 WWW.Example.org/한글!",
           ["Https://example.com/a(b(c))", "WWW.Example.org/한글"])
    expect("“https://example.com/한글?x=가&next=www.example.com#위치”를 참고",
           ["https://example.com/한글?x=가&next=www.example.com#위치"])
    expect("참고 [http://example.org/items[2]]와 <https://example.org/a%20b>.",
           ["http://example.org/items[2]", "https://example.org/a%20b"])
    expect("http://localhost:8080 http://127.0.0.1:80/ https://[::1]:443",
           ["http://localhost:8080", "http://127.0.0.1:80/", "https://[::1]:443"])
    expect("https://a.com\u{e000}www.b.org\u{f8ff}https://c.net\u{fffc}",
           ["https://a.com", "www.b.org", "https://c.net"])

    for value in [
        "", "https://", "http://e", "https://example.c", "www.", "www.example",
        "example.org", "mailto:www.example.org", "https://example.com입니다", "https://example.co.kr에서",
        "https://-example.org", "https://a..com",
        "https://999.0.0.1", "https://[wrong]", "foo@www.example.com", "abc.www.example.com",
        "www.example.com@example.org", "글자https://example.com", "ftp://www.example.com",
        "https://user:pass@example.org", "https://example.org:0", "http://example.org:65536",
        "https://example.org/a%2", "https://example.org/a\\b",
        "https://example.org/" + String(repeating: "a", count: 2048),
        "https://example.org/" + String(repeating: "나", count: 300)
    ] {
        expect(value, [])
    }

    // A partial manual link or inline code suppresses the whole automatic link.
    let text = "https://a.com/one https://b.com/two https://c.com/three"
    let source = text as NSString
    let manual = InlineRun(range: source.range(of: "one"), style: InlineStyle(href: "https://other.org"))
    let code = InlineRun(range: source.range(of: "b.com"), style: InlineStyle(marks: InlineStyle.code))
    let bold = InlineRun(range: source.range(of: "three"), style: InlineStyle(marks: InlineStyle.bold))
    expect(text, ["https://c.com/three"], excluding: [manual, code, bold])
    expect(text, ["https://a.com/one", "https://b.com/two", "https://c.com/three"], excluding: [bold])
}
