import AppKit

@MainActor
func checkSeededFind(_ seed: UInt64) throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    var random = EditRandom(state: seed)
    let title = random.pick(["검토", "📚 안건", "한글"])
    let rows = (0..<6).map { index in
        WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\(title) \(index) 결론")])
    }
    let home = try store.create(.document, name: "기준", parent: nil)
    let target = try store.create(.document, name: "회의", parent: nil, rows: rows)
    let other = try store.create(.document, name: "자료", parent: nil)
    let owner = WorkspaceWindow(store: store)
    defer { owner.close() }
    try owner.start()
    try owner.openPaneTab(home.id)
    try owner.openPaneTab(target.id)
    let tab = owner.paneLayout.activeTab!.id
    guard let child = owner.detachTab(tab, at: CGPoint(x: 450, y: 480)) else {
        throw WorkspaceIssue("시드 \(seed) 검색 대상 탭을 분리하지 못했습니다.")
    }
    defer { child.close() }
    try child.openPaneTab(other.id)
    let source = owner.editor
    var snapshot = FindSnapshot()
    for row in rows {
        owner.navigation.toggle(.branch(row.id))
        snapshot.append(row, in: store.id, document: target.id, path: target.name)
    }
    owner.updateNavigation()
    let hits = FindMatcher.search(snapshot.items, query: "결론", options: FindOptions(), limit: rows.count).hits
    precondition(hits.count == rows.count && owner.panel.pins.count == rows.count)
    for step in 1...24 {
        let i = random.pick(Array(rows.indices))
        let row = rows[i]
        let context = "시드 \(seed) 검색·즐겨찾기 \(step)단계"
        try child.openPaneTab(other.id)
        if random.pick([true, false]) {
            try owner.openDestination(owner.panel.pins[i])
            guard child.currentTarget == .branch(row.id) else { throw WorkspaceIssue(context + " 가지 이동 실패") }
        } else {
            let hit = hits.first { $0.item.id.target == .row(id: row.id, offset: 0) }!
            guard try owner.revealFindHit(hit), let editor = child.editor,
                  let match = editor.findRanges.first, editor.selectedRange().location == match.location,
                  (editor.string as NSString).substring(with: match) == "결론" else {
                throw WorkspaceIssue(context + " 검색 결과의 강조 범위 불일치")
            }
        }
        guard owner.editor === source, child.paneLayout.activeTab?.id == tab,
              child.editor?.workspaceRowID == row.id, owner.panes.contents.count == 3 else {
            throw WorkspaceIssue(context + " 원래 창의 편집기 또는 대상 탭 변경")
        }
    }
    print("시드 \(seed) 분리 창의 검색 결과·즐겨찾기 이동 24단계 통과")
}
