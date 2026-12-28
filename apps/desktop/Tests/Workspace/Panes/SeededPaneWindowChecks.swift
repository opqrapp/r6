import AppKit

@MainActor
func checkSeededPaneCaret(seed: UInt64) throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    var random = EditRandom(state: seed)
    let prefix = random.pick(["회의", "👩🏽‍💻", "가와 일정", "초안 🎨"])
    let caret = NSRange(location: prefix.utf16.count, length: 0)
    let notes = try ["기획", "개발"].map { name in
        let row = WorkspaceRow(depth: 0, content: [.init(type: .text, text: prefix + " 기록")])
        return try store.create(.document, name: name, parent: nil, rows: [row])
    }
    let (changed, unchanged) = random.pick([(notes[0], notes[1]), (notes[1], notes[0])])
    do {
        let owner = WorkspaceWindow(store: store)
        defer { owner.closePreservingPaneArchive() }
        try owner.start()
        for note in notes { try owner.openPaneTab(note.id) }
        guard let tab = owner.paneLayout.activeTab?.id,
              let child = owner.detachTab(tab, at: CGPoint(x: 420, y: 470)) else {
            throw WorkspaceIssue("시드 \(seed) 커서 복원 검사 중 탭 분리 실패")
        }
        defer { child.closePreservingPaneArchive() }
        owner.editor?.setSelectedRange(caret)
        child.editor?.setSelectedRange(caret)
        try owner.saveForClose()
    }

    // Keep the row ID but change the text while both windows are closed.
    let snapshot = try store.load(changed.id)
    var rows = snapshot.rows
    rows[0].content = [.init(type: .text, text: "다른 곳에서 바뀐 긴 문장")]
    _ = try store.save(changed.id, revision: snapshot.revision, rows: rows)
    let restored = WorkspaceWindow(store: store)
    defer { restored.close() }
    try restored.start()
    let updated = restored.panes.session(for: changed.id)?.editor.selectedRange()
    let preserved = restored.panes.session(for: unchanged.id)?.editor.selectedRange()
    guard restored.paneLayout.groups.count == 2, updated == NSRange(location: 0, length: 0), preserved == caret else {
        throw WorkspaceIssue("시드 \(seed) \(changed.name) 변경 후 커서 기대 0, 실제 \(String(describing: updated)), "
                             + "유지 탭 기대 \(caret), 실제 \(String(describing: preserved))")
    }
    print("시드", seed, "분리 창 복원 시 변경된 문서 커서 초기화와 같은 판의 커서 유지 통과")
}

@MainActor
func checkSeededPaneWindows(seed: UInt64) throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appending(component: UUID().uuidString)
    let store = try WorkspaceStore(url: url, create: true)
    defer {
        clearNavigationHistory(store)
        try? files.removeItem(at: url)
    }
    let ids = try (0..<8).map { try store.create(.document, name: "기록 \($0)", parent: nil).id }
    var random = EditRandom(state: seed)
    let primary = WorkspaceWindow(store: store)
    defer { primary.close() }
    try primary.start()
    let first = primary.currentID!
    try primary.openPaneTab(first)
    let second = random.pick(ids.filter { $0 != first })
    try primary.openPaneTab(second)
    let third = random.pick(ids.filter { primary.panes.owner(of: $0) == nil })
    try primary.openPaneTab(third)
    let tab = primary.paneLayout.activeTab!.id
    guard let child = primary.detachTab(tab, at: CGPoint(x: 420, y: 470)) else {
        throw WorkspaceIssue("시드 \(seed) 탭 분리 실패")
    }
    defer { child.close() }
    let fourth = random.pick(ids.filter { primary.panes.owner(of: $0) == nil })
    try child.openPaneTab(fourth)

    // Each window has two distinct visits. Stepping in one must leave the other cursor alone.
    primary.performPaneAction(.back)
    child.performPaneAction(.back)
    let back = primary.currentID == first && child.currentID == third
    primary.performPaneAction(.forward)
    child.performPaneAction(.forward)
    let forward = primary.currentID == second && child.currentID == fourth

    for id in ids where primary.panes.owner(of: id) == nil {
        try random.pick([primary, child]).openPaneTab(id)
    }
    var expected = Dictionary(uniqueKeysWithValues: ids.map { ($0, "") })
    let panes = primary.panes
    for step in 1...120 {
        let id = random.pick(ids)
        let action = random.pick(["open", "edit", "move", "reopen", "save", "remote"])
        let path = "시드 \(seed) 창 이동 \(step)단계 \(action)"
        guard let (source, tab) = panes.owner(of: id), let session = panes.session(for: id) else {
            throw WorkspaceIssue("\(path) 문서 탭 누락")
        }
        let other = source === child ? primary : child
        let editor = session.editor
        switch action {
        case "edit":
            source.activateTab(tab)
            let suffix = random.pick(["글", "🎨", "추가"])
            editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            editor.insertText(suffix, replacementRange: NSRange(location: NSNotFound, length: 0))
            expected[id, default: ""] += suffix
            guard session.dirty, !other.canApplyRemote([id]) else {
                throw WorkspaceIssue("\(path) 미저장 문서 보호 실패")
            }
        case "move" where source.paneLayout.tabs.count > 1:
            let caret = editor.selectedRange()
            let index = random.pick([0, other.paneLayout.tabs.count])
            guard source.transferTab(tab, to: other, at: index),
                  other.paneLayout.tabIDs[index] == tab, other.current === session,
                  editor.selectedRange() == caret, other.window?.firstResponder === editor else {
                throw WorkspaceIssue("\(path) 이동 후 편집기 또는 선택 범위 불일치")
            }
        case "reopen" where source.paneLayout.tabs.count > 1:
            source.performPaneAction(.closeTab(tab))
            guard panes.owner(of: id) == nil else { throw WorkspaceIssue("\(path) 닫은 탭이 남음") }
            try source.reopenPanes()
            guard source.currentID == id, source.paneLayout.activeTab?.id == tab else {
                throw WorkspaceIssue("\(path) 닫은 탭 복구 실패")
            }
        case "save", "remote":
            try source.saveSession(session)
            let stored = try store.load(id)
            guard !session.dirty, (stored.rows[0].content.first?.text ?? "") == expected[id] else {
                throw WorkspaceIssue("\(path) 저장 본문 불일치")
            }
            if action == "remote" {
                let selected = source.currentID
                let text = "원격 \(step)"
                var rows = stored.rows
                rows[0].content = [.init(type: .text, text: text)]
                _ = try store.save(id, revision: stored.revision, rows: rows)
                try other.refreshRemote([id])
                expected[id] = text
                guard source.currentID == selected, panes.owner(of: id)?.tab == tab else {
                    throw WorkspaceIssue("\(path) 원격 갱신이 선택 탭을 바꿈")
                }
            }
        default:
            let selected = other.currentID
            try other.openPaneTab(id)
            guard source.editor === editor, other.currentID == selected,
                  source.window?.firstResponder === editor else {
                throw WorkspaceIssue("\(path) 다른 창의 열린 문서로 이동 실패")
            }
        }
        let visible = primary.paneLayout.tabIDs + child.paneLayout.tabIDs
        guard visible.count == ids.count, Set(visible) == Set(panes.contents.keys),
              ids.allSatisfy({ panes.session(for: $0)?.editor.string == expected[$0] }) else {
            throw WorkspaceIssue("\(path) 탭 중복 또는 편집 내용 변경")
        }
        for window in [primary, child] {
            let dirty = window.paneLayout.tabIDs.contains { panes.contents[$0]?.session.dirty == true }
            guard window.window?.isDocumentEdited == dirty else {
                throw WorkspaceIssue("\(path) 미저장 표시 불일치")
            }
        }
    }
    guard back && forward else {
        throw WorkspaceIssue("시드 \(seed) 창별 뒤로 \(back), 앞으로 \(forward)")
    }
    try checkWindowQuit(primary, child, contents: expected)
    print("시드", seed, "두 창 탭 방문·편집·이동·저장·원격 갱신 120단계와 복원 통과")
}

@MainActor
private func checkRemoteFocusRemoval(in owner: WorkspaceWindow) throws {
    let other = owner.currentID!
    let rows = [WorkspaceRow(depth: 0, content: [.init(type: .text, text: "회의")]),
                WorkspaceRow(depth: 1, content: [.init(type: .text, text: "가격")])]
    let doc = try owner.store.create(.document, name: "원격 삭제", parent: nil, rows: rows)
    try owner.refresh()
    try owner.openPaneTab(doc.id)
    let tab = owner.paneLayout.activeTab!.id
    let editor = owner.editor!
    editor.allowsMotion = false
    editor.focus(on: 1)
    try owner.openPaneTab(other)
    guard owner.paneView.tabs[tab]?.toolTip?.hasSuffix(" › 가격") == true else {
        throw WorkspaceIssue("비활성 탭에 집중한 가지의 이름이 없음")
    }
    _ = try owner.store.save(doc.id, revision: doc.revision, rows: [rows[0]])
    let edit = RemoteEdit(document: doc.id, before: [:], boundary: nil)
    try owner.refreshRemote([doc.id], transitions: [doc.id: edit])
    guard owner.currentID == other, editor.focusID == nil,
          owner.paneView.tabs[tab]?.toolTip == owner.path(doc) else {
        throw WorkspaceIssue("원격으로 삭제한 가지가 비활성 탭 경로에 남음")
    }
}

@MainActor
private func checkWindowQuit(_ primary: WorkspaceWindow, _ child: WorkspaceWindow,
                             contents: [String: String]) throws {
    guard let documents = NSDocumentController.shared as? AuthDocumentController else {
        throw WorkspaceIssue("종료 검사 문서 관리자 준비 실패")
    }
    let app = WorkspaceApplication(session: AuthSession(), documents: documents)
    app.registerWindow(primary)
    app.registerWindow(child)
    var expected = contents
    primary.window?.makeKeyAndOrderFront(nil)
    for (front, closing) in [(child, false), (primary, false), (primary, true)] {
        guard let active = front.currentID, let editor = front.editor, let window = front.window else {
            throw WorkspaceIssue("종료할 창의 활성 문서가 없음")
        }
        window.makeKeyAndOrderFront(nil)
        let first = NSApp.orderedWindows.first { $0 === primary.window || $0 === child.window }
        guard first === window, window.firstResponder === editor else {
            throw WorkspaceIssue("종료 전 활성 창이나 편집기 불일치")
        }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertText("최종 편집", replacementRange: NSRange(location: NSNotFound, length: 0))
        expected[active, default: ""] += "최종 편집"
        let back = front === child ? primary : child
        let order = front.paneLayout.tabIDs + back.paneLayout.tabIDs
        if closing {
            child.window?.orderOut(nil)
            child.importing = true
            let blocked = !app.prepareToQuit()
            child.importing = false
            guard blocked else { throw WorkspaceIssue("숨긴 창에서 파일을 가져오는 중에 종료가 허용됨") }
        }
        guard app.prepareToQuit() else { throw WorkspaceIssue("창 종료 준비 실패") }
        if closing {
            for owner in app.windows { owner.closePreservingPaneArchive() }
            guard app.windows.isEmpty else { throw WorkspaceIssue("계정 전환 후 창이 남음") }
        }
        let restored = WorkspaceWindow(store: primary.store)
        defer { restored.close() }
        try restored.start()
        guard restored.currentID == active, restored.paneLayout.tabIDs == order,
              expected.allSatisfy({ restored.panes.session(for: $0.key)?.editor.string == $0.value }) else {
            throw WorkspaceIssue("종료 직전 편집한 창과 다른 창의 탭이나 내용 복원 실패")
        }
        if closing { try checkRemoteFocusRemoval(in: restored) }
    }
}
