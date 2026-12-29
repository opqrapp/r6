import Foundation

func checkWebLinkTargets() throws {
    let first = "https://example.org/first"
    let second = "https://example.org/second"
    let text = "🎯기획안둘 끝"
    let row = Row(id: 1, depth: 0, text: text, runs: [
        InlineRun(range: NSRange(2..<4), style: InlineStyle(marks: InlineStyle.bold, href: first)),
        InlineRun(range: NSRange(4..<5), style: InlineStyle(href: first)),
        InlineRun(range: NSRange(5..<6), style: InlineStyle(href: second))
    ])
    func resolve(_ range: Range<Int>) -> WebLinkTarget? {
        WebLinkTarget.resolve(in: row, selection: NSRange(range))
    }
    let target = WebLinkTarget(range: NSRange(2..<5), address: first, isAutomatic: false)
    for range in [2..<2, 3..<3, 4..<4, 2..<4, 3..<5, 2..<5] {
        precondition(resolve(range) == target)
    }
    precondition(resolve(5..<5) == nil && resolve(4..<6) == nil)
    precondition(resolve(5..<6)?.address == second && resolve(6..<6)?.address == second)
    precondition(resolve(6..<7) == nil && resolve(7..<7) == nil)
    precondition(resolve(1..<3) == nil && resolve(5..<20) == nil)
    precondition(WebLinkTarget.resolve(in: row, selection: NSRange(location: NSNotFound, length: 0)) == nil)
    precondition((try? target.replacingAutomatic(in: row, with: second)) == nil)
    precondition(row.settingWebLink(nil, in: target.range) == [
        InlineRun(range: NSRange(2..<4), style: InlineStyle(marks: InlineStyle.bold)), row.runs[2]
    ])
    checkUnlinkingAddresses()
    try checkAutomaticWebLinkEditing()
    try checkMixedWebLinkStyles()
}

private func checkUnlinkingAddresses() {
    let first = "www.example.org/기획🌱"
    let second = "https://example.org/next"
    let text = "📚 (\(first)). 참고 \(second)!"
    let source = text as NSString
    let one = source.range(of: first)
    let two = source.range(of: second)
    let part = source.range(of: "기획🌱")
    let plain = InlineStyle(marks: InlineStyle.noAutoLink)
    let bold = InlineStyle(marks: InlineStyle.bold)
    let manual = "https://other.example.org"
    var row = Row(id: 1, depth: 0, text: text, runs: [InlineRun(range: part, style: bold)])
    row.runs = row.settingWebLink(nil, in: one)
    precondition(row.hasValidRuns && row.text == text)
    precondition(row.runs == [
        InlineRun(range: NSRange(one.location..<part.location), style: plain),
        InlineRun(range: part, style: InlineStyle(marks: InlineStyle.noAutoLink | InlineStyle.bold))
    ])
    precondition(WebLinkTarget.resolve(in: row, selection: part) == nil)
    precondition(WebLinkTarget.resolve(in: row, selection: two)?.isAutomatic == true)
    let unlinked = row.runs
    row.runs = row.settingWebLink(manual, in: one)
    precondition(row.runs.map(\.style.marks) == [0, InlineStyle.bold])
    precondition(WebLinkTarget.resolve(in: row, selection: part)?.address == manual)
    precondition(row.settingWebLink(nil, in: one) == unlinked)

    // Removing a link placed over just the path must not bring the automatic URL back.
    row.runs = [InlineRun(range: part, style: InlineStyle(href: manual))]
    row.runs = row.settingWebLink(nil, in: part)
    precondition(row.runs == [InlineRun(range: part, style: plain)])
    precondition(WebLinkTarget.resolve(in: row, selection: one) == nil)

    let both = NSUnionRange(one, two)
    row.runs = [InlineRun(range: both, style: InlineStyle(href: manual))]
    row.runs = row.settingWebLink(nil, in: both)
    precondition(row.runs == [InlineRun(range: one, style: plain), InlineRun(range: two, style: plain)])
    precondition(row.settingWebLink(nil, in: both) == row.runs)
    precondition(DetectedWebLink.detect(in: text, excluding: row.runs).isEmpty)
}

private func checkAutomaticWebLinkEditing() throws {
    let address = "www.example.org/기획🌱"
    let text = "📚 참고 (\(address)). 다음"
    let source = text as NSString
    let range = source.range(of: address)
    let bold = InlineStyle(marks: InlineStyle.bold)
    let italic = InlineStyle(marks: InlineStyle.italic)
    let manual = InlineStyle(href: "https://example.org")
    let row = Row(id: 5, depth: 2, text: text, style: .quote, runs: [
        InlineRun(range: source.range(of: "www."), style: bold),
        InlineRun(range: source.range(of: "기획🌱"), style: italic),
        InlineRun(range: source.range(of: "다음"), style: manual)
    ])
    let target = WebLinkTarget(range: range, address: address, isAutomatic: true)
    for selection in [source.range(of: "기획"), range, NSRange(location: NSMaxRange(range), length: 0)] {
        precondition(WebLinkTarget.resolve(in: row, selection: selection) == target)
    }
    let unchanged = try target.replacingAutomatic(in: row, with: address).row
    precondition(unchanged.text == row.text && unchanged.runs == row.runs)
    for path in ["기획🌼", "자료", "기획🌱/v2", "초안/기획🌱", "기"] {
        let next = "www.example.org/\(path)"
        let result = try target.replacingAutomatic(in: row, with: next).row
        let updated = result.text as NSString
        precondition(result.id == row.id && result.depth == row.depth && result.style == row.style)
        precondition(result.text == "📚 참고 (\(next)). 다음")
        precondition(result.runs == [
            InlineRun(range: updated.range(of: "www."), style: bold),
            InlineRun(range: updated.range(of: path), style: italic),
            InlineRun(range: updated.range(of: "다음"), style: manual)
        ])
    }
    for invalid in ["", "ftp://example.org", "https://", "www.example.org/(", "www.example.org.",
                    "www.a.co www.b.co", "www.a.co/a,www.b.co", "www.example.org/" + String(repeating: "a", count: 2048)] {
        precondition((try? target.replacingAutomatic(in: row, with: invalid)) == nil, invalid)
    }
    var changed = row
    changed.style = .code
    precondition(WebLinkTarget.resolve(in: changed, selection: range) == nil)
    changed = row
    changed.runs = [InlineRun(range: range, style: manual)]
    precondition(WebLinkTarget.resolve(in: changed, selection: range)?.isAutomatic == false)
    precondition((try? target.replacingAutomatic(in: changed, with: "https://example.org")) == nil)
}

private func checkMixedWebLinkStyles() throws {
    let old = "https://a.co/🍫가"
    let path = (old as NSString).range(of: "🍫가")
    let bold = InlineStyle(marks: InlineStyle.bold)
    let mixed = InlineStyle(marks: InlineStyle.bold | InlineStyle.italic)
    let row = Row(id: 4, depth: 0, text: old, runs: [
        InlineRun(range: (old as NSString).range(of: "🍫"), style: mixed),
        InlineRun(range: (old as NSString).range(of: "가"), style: bold)
    ])
    let target = WebLinkTarget.resolve(in: row, selection: path)!
    let (result, replaced) = try target.replacingAutomatic(in: row, with: "https://a.co/🍩나")
    precondition(replaced == path)
    precondition(result.runs == [InlineRun(range: path, style: bold)])

    let dotted = Row(id: 8, depth: 0, text: "참고 www.example.org.")
    let caret = NSRange(location: 6, length: 0)
    let link = WebLinkTarget.resolve(in: dotted, selection: caret)!
    let input = try link.replacingAutomatic(in: dotted, with: "www.example.org.uk")
    precondition(input.row.text == "참고 www.example.org.uk.")
    precondition(input.replaced == NSRange(location: NSMaxRange(link.range), length: 0))
}
