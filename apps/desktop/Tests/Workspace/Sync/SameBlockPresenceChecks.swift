import AppKit

/// A different workspace ID and sequence on each side rule out using the receiver's
/// latest sequence number as a proxy for the text a collaborator actually saw.
@MainActor
func checkSameBlockPresence(_ host: WorkspaceWindow, _ client: WorkspaceWindow) async throws {
    guard let first = host.editor, let second = client.editor else { throw SyncFailure.invalid }
    let here = NSRange(location: NSNotFound, length: 0)
    let initial = first.outline.rows[0].text
    let highlight = (initial as NSString).range(of: "회의")
    guard highlight.location != NSNotFound else { throw SyncFailure.invalid }

    func shows(_ window: WorkspaceWindow, _ range: NSRange) -> Bool {
        guard let peer = window.detail.presence.peers.first, let editor = window.editor,
              let row = editor.workspace?.ids[editor.outline.rows[0].id] else { return false }
        let point = peer.location
        return point.rowID == row && point.endRowID == row && point.offset == range.location &&
            point.endOffset == NSMaxRange(range) && point.hasSelection == (range.length > 0)
    }

    let prefix = "🌿 "
    let before = NSRange(location: NSMaxRange(highlight), length: 0)
    // In 회의회의 a string diff alone cannot identify which copy was just inserted.
    for (insertion, prefix, paste) in [(0, prefix, false), (highlight.location, "회의", false),
                                      (highlight.location, "회의", true)] {
        second.setSelectedRange(highlight)
        try await eventuallyShared("상대가 같은 블록에서 선택한 단어") { shows(host, highlight) }
        guard let message = host.detail.presence.peers.first, let row = second.workspaceRowID,
              let point = second.location(clientID: message.clientID, documentID: message.location.documentID,
                                          activity: .viewing, pointer: PresencePoint(rowID: row, offset: highlight.location))
        else { throw SyncFailure.invalid }
        var pointer = message
        pointer.location = PresenceCursors().anchored(point, in: client)
        try checkCursorEncoding(pointer.location)
        let gap = NSRange(location: insertion, length: 0)
        first.endTypingGroup()
        first.setSelectedRange(gap)
        if paste {
            first.editSelections([gap], pasting: prefix)
        } else {
            for letter in prefix { first.insertText(String(letter), replacementRange: here) }
        }
        let shifted = NSRange(location: highlight.location + prefix.utf16.count, length: highlight.length)
        // No await here. The peer cannot have received the insert or sent a corrected selection yet.
        guard shows(host, shifted) else {
            let action = paste ? "붙여넣기" : "입력"
            throw WorkspaceIssue("'\(prefix)' \(action) 후 저장 전 상대 선택이 원래 글자를 따라가지 않았습니다.")
        }
        let projected = PresenceCursors().projected(pointer, in: host).location
        guard projected.offset == shifted.location, projected.endOffset == NSMaxRange(shifted),
              projected.pointerOffset == shifted.location else { throw WorkspaceIssue("선택과 포인터가 서로 다른 위치로 이동했습니다.") }
        try host.saveCurrent()
        guard shows(host, shifted) else { throw WorkspaceIssue("저장 후 상대 선택이 이전 위치로 돌아갔습니다.") }
        try await eventuallyShared("앞쪽 삽입 후 양쪽 선택 위치") {
            second.selectedRange() == shifted && shows(host, shifted)
        }

        if prefix == "회의" {
            first.undo(nil)
            guard shows(host, highlight) else { throw WorkspaceIssue("반복어 입력을 취소한 뒤 원래 선택이 사라졌습니다.") }
            try await eventuallyShared("삽입한 반복어만 취소") {
                second.outline.rows[0].text == initial && second.selectedRange() == highlight && shows(host, highlight)
            }
            first.redo(nil)
            try await eventuallyShared("반복어 입력 복원 후 원래 단어의 선택") {
                second.selectedRange() == shifted && shows(host, shifted)
            }
        }
        first.setSelectedRange(NSRange(location: NSMaxRange(shifted), length: 0))
        try await eventuallyShared("블록 중간에 머문 커서") { shows(client, first.selectedRange()) }
        second.setSelectedRange(NSRange(location: insertion, length: prefix.utf16.count))
        second.deleteBackward(nil)
        guard shows(client, before) else { throw WorkspaceIssue("앞쪽 글을 지워도 상대 커서가 이동하지 않았습니다.") }
        try await eventuallyShared("삭제 전후 커서 일치") {
            first.outline.rows[0].text == initial && first.selectedRange() == before && shows(client, before)
        }
    }
    print("같은 블록의 삽입·삭제, 반복어 입력과 붙여넣기·실행 취소 후 커서와 선택 위치 보존 통과")

    // Both users type at exactly the same gap before either worker gets the main actor.
    let sun = "☀️"
    let moon = "🌙"
    second.setSelectedRange(before)
    first.insertText(sun, replacementRange: here)
    second.insertText(moon, replacementRange: here)
    try host.saveCurrent()
    try client.saveCurrent()
    func after(_ word: String, in text: String) -> NSRange {
        let match = (text as NSString).range(of: word)
        return NSRange(location: NSMaxRange(match), length: 0)
    }
    try await eventuallyShared("동시 삽입 직후 각자의 글자 뒤에 놓인 상대 커서") {
        let joined = first.outline.rows[0].text
        guard second.outline.rows[0].text == joined, joined.contains(sun), joined.contains(moon) else { return false }
        let a = after(sun, in: joined)
        let b = after(moon, in: joined)
        return first.selectedRange() == a && second.selectedRange() == b && shows(host, b) && shows(client, a)
    }
    let joined = second.outline.rows[0].text
    let parked = after("회의", in: joined)
    // Marked text delays the operation stream on one side while the cursor moves on the other.
    second.setSelectedRange(NSRange(location: 0, length: 0))
    second.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: here)
    first.setSelectedRange(NSRange(location: 0, length: 0))
    first.insertText(prefix, replacementRange: here)
    try host.saveCurrent()
    first.setSelectedRange(after("회의", in: first.outline.rows[0].text))
    try await eventuallyShared("한글 조합으로 본문 수신이 지연되는 동안의 상대 커서") {
        guard try host.store.pendingSync() == nil, shows(client, parked) else { return false }
        return second.hasMarkedText() && second.outline.rows[0].text == joined &&
            second.presencePosition(line: 0, offset: parked.location) == parked.location + 1
    }
    second.insertText("한", replacementRange: here)
    try await eventuallyShared("조합 확정과 원격 갱신 후 두 편집자의 실제 커서 일치") {
        let text = first.outline.rows[0].text
        return second.outline.rows[0].text == text && text.contains("한") &&
            first.selectedRange() == after("회의", in: text) && second.selectedRange() == after("한", in: text) &&
            shows(host, second.selectedRange()) && shows(client, first.selectedRange())
    }
    let previous = first.outline.rows[0].text
    first.endTypingGroup()
    first.setSelectedRange(NSRange(location: 0, length: previous.utf16.count))
    first.insertText("🪴", replacementRange: here)
    // With no common atom, the old text cannot display a column inside the new draft.
    guard let pending = host.detail.presence.snapshot(for: host, anchored: true),
          pending.offset == 0, pending.endOffset == 0, pending.endAnchor == nil else {
        throw WorkspaceIssue("블록 전체를 교체하는 동안 아직 공유되지 않은 위치가 표시됐습니다.")
    }
    try host.saveCurrent()
    try await eventuallyShared("전체 교체 후 새 문자의 실제 위치") {
        second.outline.rows[0].text == "🪴" && shows(client, NSRange(location: 2, length: 0))
    }
    first.undo(nil)
    try await eventuallyShared("전체 교체 취소 후 블록과 커서 복원") {
        first.outline.rows[0].text == previous && second.outline.rows[0].text == previous &&
            shows(client, first.selectedRange()) && shows(host, second.selectedRange())
    }
    print("같은 블록 같은 위치의 동시 입력, 한글 조합 중 본문보다 먼저 도착한 상대 커서와 조합 확정 통과")
    try await checkUndoBetweenCopies(host, client)
}

@MainActor
private func checkUndoBetweenCopies(_ host: WorkspaceWindow, _ client: WorkspaceWindow) async throws {
    guard let first = host.editor, let second = client.editor else { throw SyncFailure.invalid }
    let here = NSRange(location: NSNotFound, length: 0)
    let original = first.outline.rows[0].text as NSString
    let word = original.range(of: "회의")
    guard word.location != NSNotFound else { throw SyncFailure.invalid }
    let start = NSRange(location: word.location, length: 0)

    func both(_ inserted: String) -> Bool {
        let expected = original.replacingCharacters(in: start, with: inserted)
        return first.outline.rows[0].text == expected && second.outline.rows[0].text == expected
    }
    func originalIsSelected(after prefix: String) -> Bool {
        let range = NSRange(location: word.location + prefix.utf16.count, length: word.length)
        guard let point = host.detail.presence.peers.first?.location else { return false }
        return both(prefix) && second.selectedRange() == range &&
            point.offset == range.location && point.endOffset == NSMaxRange(range)
    }

    first.endTypingGroup()
    first.setSelectedRange(start)
    first.insertText("회", replacementRange: here)
    first.insertText("의", replacementRange: here)
    try await eventuallyShared("선택한 단어 앞에 같은 단어 삽입") { both("회의") }
    second.setSelectedRange(NSRange(location: NSMaxRange(word), length: 0))
    second.insertText("★", replacementRange: here)
    try await eventuallyShared("두 단어 사이에 다른 사용자가 별표 삽입") { both("회의★") }
    second.insertText("!", replacementRange: here)
    second.setSelectedRange(NSRange(location: NSMaxRange(word) + 2, length: word.length))
    try await eventuallyShared("두 번째 변경 이후 원래 단어 선택") { originalIsSelected(after: "회의★!") }
    first.undo(nil)
    try await eventuallyShared("새 단어만 취소하고 동료가 쓴 기호와 원래 선택 보존") {
        originalIsSelected(after: "★!")
    }
    first.redo(nil)
    try await eventuallyShared("동료가 쓴 기호 앞에 내 단어만 복원") { originalIsSelected(after: "회의★!") }
    print("반복어 사이에 동료가 두 번 입력한 뒤 실행 취소·다시 실행과 선택 위치 보존 통과")
}

private func checkCursorEncoding(_ point: PresenceLocation) throws {
    let bytes = try JSONEncoder().encode(point)
    let decoded = try JSONDecoder().decode(PresenceLocation.self, from: bytes)
    guard decoded == point, decoded.valid, decoded.anchor != nil, decoded.endAnchor != nil,
          decoded.pointerAnchor != nil, !String(decoding: bytes, as: UTF8.self).contains("회의") else {
        throw SyncFailure.invalid
    }
    var bad = point
    for malformed in ["", "8", "8000000000", "80000000z8", String(repeating: "8", count: 513)] {
        bad.anchor = SyncTextAnchor(key: malformed, preferNext: true)
        guard !bad.valid else { throw SyncFailure.invalid }
    }
    bad = point
    bad.pointerOffset = nil
    bad.pointerRowID = nil
    guard !bad.valid else { throw SyncFailure.invalid }
    let legacy = Data(#"{"participants":[],"role":"editor","seq":1}"#.utf8)
    guard try JSONDecoder().decode(PresencePage.self, from: legacy).supportsAnchors == nil else {
        throw SyncFailure.invalid
    }
}
