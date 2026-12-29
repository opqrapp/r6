import Foundation

@MainActor
func checkWorkspaceInlineStyles() throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try WorkspaceStore(url: root, create: true)
    let href = "https://example.org/notes"
    let address = "www.example.org"
    let text = "정리 👩🏽‍💻 일정 \(address)"
    let target = (text as NSString).range(of: "👩🏽‍💻")
    let original = WorkspaceRow(depth: 0, content: [.init(type: .text, text: text)])
    let id = try store.create(.document, name: "글자 서식", parent: nil, rows: [original]).id
    let snapshot = try store.load(id)
    let workspace = WorkspaceContent()
    let tree = try workspace.load(snapshot.rows)
    let style = InlineStyle(marks: InlineStyle.bold | InlineStyle.strike, href: href)
    let runs = [
        InlineRun(range: target, style: style),
        InlineRun(range: (text as NSString).range(of: address), style: InlineStyle(marks: InlineStyle.noAutoLink))
    ]
    try tree.setRuns(runs, at: 0)
    try tree.setStyle(.heading3, at: 0)
    let styled = try workspace.rows(tree.rows)
    precondition(styled[0].content == [
        .init(type: .style, style: .heading3), .init(type: .text, text: "정리 "),
        .init(type: .text, text: "👩🏽‍💻", marks: style.marks, href: href), .init(type: .text, text: " 일정 "),
        .init(type: .text, text: address, marks: 16)
    ])
    _ = try store.save(id, revision: snapshot.revision, rows: styled)
    let reopened = try WorkspaceStore(url: root, create: false).load(id)
    let content = WorkspaceContent()
    let restored = try content.load(reopened.rows)
    precondition(reopened.rows == styled && restored.rows[0].runs == runs && restored.rows[0].text == text)
    try restored.setRuns([], at: 0)
    let cleared = try content.rows(restored.rows)
    precondition(cleared[0].content == [.init(type: .style, style: .heading3), .init(type: .text, text: text)])
    try restored.setRuns(runs, at: 0)
    let roundTrip = try content.rows(restored.rows)
    precondition(roundTrip == styled)

    // An inline link never turns a page attachment into a URL or changes its offset.
    let page = WorkspacePart(type: .link, fileID: UUID().uuidString, name: "자료")
    let source: [WorkspacePart] = [.init(type: .text, text: "\u{e000}"), page, .init(type: .text, text: "가")]
    let tokens = WorkspaceContent()
    let withPage = try tokens.load([WorkspaceRow(depth: 0, content: source)])
    let span = NSRange(location: 2, length: 2)
    try withPage.setRuns([InlineRun(range: span, style: style)], at: 0)
    let exported = try tokens.rows(withPage.rows)[0].content
    precondition(exported[0] == source[0] && exported[1] == page)
    precondition(exported[2] == WorkspacePart(type: .text, text: "가", marks: style.marks, href: href))
    precondition(exported.inlineRuns == withPage.rows[0].runs)

    precondition(WorkspacePart(type: .text, text: "글", marks: 31, href: href).validInlineStyle)
    for invalid in [WorkspacePart(type: .text, text: "글", marks: 32),
                    .init(type: .text, text: "글", href: "file:///etc/hosts"),
                    .init(type: .link, marks: 1, fileID: page.fileID)] {
        do {
            _ = try WorkspaceContent().load([WorkspaceRow(depth: 0, content: [invalid])])
            preconditionFailure("유효하지 않은 글자 서식")
        } catch CocoaError.fileReadCorruptFile {}
    }
}
