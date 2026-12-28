import AppKit

@MainActor
func checkSeededFind(_ seed: UInt64) throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try WorkspaceStore(url: directory, create: true)
    defer { clearNavigationHistory(store) }
    var random = EditRandom(state: seed)
    let title = random.pick(["검토", "📚 안건", "한글"])
    let meeting = seed.isMultiple(of: 2) ? "회의" : "회의"
    let rows = (0..<6).map { index in
        let suffix = index == 0 ? " \(meeting) ㅎㅇ \(meeting)" : ""
        return WorkspaceRow(depth: 0, content: [.init(type: .text, text: "\(title) \(index) 결론\(suffix)")])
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
    let initials = FindMatcher.search(snapshot.items, query: "ㅎㅇ", options: FindOptions(), limit: 3)
    guard initials.hits.map(\.occurrence) == [0, 1, 2], !initials.more, let last = initials.hits.last else {
        throw WorkspaceIssue("시드 \(seed) 초성 검색의 반복 결과 누락")
    }
    try child.openPaneTab(other.id)
    try checkDetachedFind(last, owner: owner, child: child, tab: tab)
    guard try owner.revealFindHit(last), let editor = child.editor,
          let match = editor.findRanges.first, editor.selectedRange().location == match.location,
          match == (editor.string as NSString).range(of: meeting, options: .backwards),
          (editor.string as NSString).substring(with: match).utf8.elementsEqual(meeting.utf8) else {
        throw WorkspaceIssue("시드 \(seed) 같은 행의 세 번째 초성 검색 결과 이동 실패")
    }
    print("시드 \(seed) 분리 창의 검색 결과·즐겨찾기 이동 24단계와 반복 초성 미리보기·이동 통과")
}

@MainActor
private func checkDetachedFind(_ hit: FindHit, owner: WorkspaceWindow, child: WorkspaceWindow, tab: UUID) throws {
    owner.quickMove(nil)
    defer { owner.panel.cancel() }
    let input = owner.panel.search.input
    let source = child.panes.contents[tab]!.editor
    let selection = source.selectedRange()
    let scroll = source.visibleRect.origin
    let original = owner.paneLayout
    let detached = child.paneLayout
    owner.previewFindHit(hit)
    guard let temporary = owner.finding.tabs?.temporary, let copy = owner.panes.contents[temporary],
          copy.session === child.panes.contents[tab]?.session, copy.editor !== source, owner.editor === copy.editor,
          copy.editor.findRanges == hit.ranges, child.paneLayout == detached, owner.window?.firstResponder === input,
          source.selectedRange() == selection, source.visibleRect.origin == scroll else {
        throw WorkspaceIssue("다른 창의 검색 결과를 열 때 해당 탭의 편집 위치가 바뀌었습니다.")
    }
    owner.previewFindHit(nil)
    precondition(owner.paneLayout == original && owner.panes.contents[temporary] == nil)
    precondition(!copy.session.hasMultipleViews && child.paneLayout == detached)

    let old = FindItem(id: hit.item.id, path: hit.item.path, text: hit.item.text + " 이전")
    let stale = FindHit(item: old, occurrence: hit.occurrence, ranges: hit.ranges)
    let revealed = try owner.revealFindHit(stale)
    precondition(!revealed && child.paneLayout == detached && owner.paneLayout == original)
}
