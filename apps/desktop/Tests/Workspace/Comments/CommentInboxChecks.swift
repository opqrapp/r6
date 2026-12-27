import AppKit

@MainActor
func checkCommentInbox() throws {
    let me = UUID().uuidString
    let peer = UUID().uuidString
    let row = CommentSegment(rowID: UUID().uuidString, start: 0, quote: "원문", prefix: "", suffix: "")
    let anchor = CommentAnchor(segments: [row])

    func thread() -> CommentThread {
        CommentThread(id: UUID().uuidString, documentID: UUID().uuidString, anchor: anchor, userID: me)
    }

    // Replaying the same events with different read marks simulates reopening the local log.
    @discardableResult
    func apply(_ item: inout CommentThread, seq: Int, author: String, body: String? = nil,
               mention: Bool = false, edit: String? = nil, seen: Bool = false) throws -> String {
        let first = item.messages.isEmpty
        let id = first ? item.id : UUID().uuidString
        let operation = CommentOperation(id: id, threadID: item.id, documentID: item.documentID,
                                         anchor: first ? item.anchor : nil, body: body,
                                         mentions: mention ? [me] : [], resolved: body == nil ? true : nil,
                                         targetID: edit)
        let event = try inboxEvent(operation, seq: seq, author: author)
        try item.apply(event, delivery: .sent, seen: seen || author == me)
        return id
    }

    var before = thread()
    let original = try apply(&before, seq: 1, author: peer, body: "검토 중")
    try apply(&before, seq: 2, author: peer, body: "@이름을 글자로만 입력")
    precondition(!before.received && !before.unread)
    var other = thread()
    try apply(&other, seq: 3, author: me, body: "내 질문", mention: true)
    precondition(other.inboxItem == nil)
    let reply = try apply(&other, seq: 4, author: peer, body: "확인했습니다.")
    try apply(&other, seq: 5, author: me, body: "감사합니다.")
    precondition(other.inboxItem?.message.id == reply && other.inboxItem?.mention == false)

    try apply(&before, seq: 6, author: peer)
    var mentioned = before
    try apply(&mentioned, seq: 7, author: peer, body: "확인 요청", mention: true, edit: original)
    try apply(&mentioned, seq: 8, author: peer, body: "내용 정정", mention: true, edit: original)
    precondition(mentioned.resolved && mentioned.unread && mentioned.inboxItem?.mention == true)
    precondition(mentioned.inboxItem?.latest.sequence == 7 && mentioned.inboxItem?.message.id == original)

    let inbox = CommentInbox(frame: NSRect(x: 0, y: 0, width: 230, height: 140))
    let names = [before.documentID: "기획안", other.documentID: "일정"]
    var opened: (thread: String, message: String)?
    inbox.onOpen = { opened = ($0, $1) }
    inbox.update(threads: [other, mentioned], names: names, error: nil)
    inbox.layoutSubtreeIfNeeded()
    let list = inbox.list
    precondition(opened == nil && list.items.map(\.threadID) == [before.id, other.id])
    list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    precondition(opened == nil)
    list.activate()
    precondition(opened?.thread == before.id && opened?.message == original)
    var read = before
    try apply(&read, seq: 7, author: peer, body: "확인 요청", mention: true, edit: original, seen: true)
    try apply(&read, seq: 8, author: peer, body: "내용 정정", mention: true, edit: original)
    precondition(!read.unread && read.received && read.resolved)
    inbox.update(threads: [other, read], names: names, error: nil)
    precondition(list.items.first?.threadID == before.id && list.selectedRow == 0)
    try apply(&read, seq: 9, author: peer, body: "멘션을 취소함", edit: original)
    precondition(read.inboxItem == nil)

    let direct = try apply(&other, seq: 10, author: peer, body: "직접 멘션", mention: true)
    try apply(&other, seq: 11, author: peer, body: "나중에 온 답글")
    precondition(other.inboxItem?.message.id == direct && other.inboxItem?.latest.sequence == 11)
    inbox.update(threads: [other, mentioned], names: names, error: nil)
    precondition(list.items.first?.threadID == other.id && list.selectedRow == 1)
    list.scrollRowToVisible(1)
    let origin = list.visibleRect.origin
    let renamed = [before.documentID: "새 이름", other.documentID: "일정"]
    inbox.update(threads: [other, mentioned], names: renamed, error: nil)
    precondition(list.selectedRow == 1 && list.visibleRect.origin == origin)
    inbox.update(threads: [other, mentioned], names: [other.documentID: "일정"], error: nil)
    precondition(list.items.count == 1 && list.selectedRow == -1)
    inbox.update(threads: [other, read], names: names, error: nil)
    precondition(list.items.map(\.threadID) == [other.id])
    print("인박스의 멘션과 답글, 편집 시점, 해결과 읽음, 선택과 스크롤 유지 통과")
}

func inboxEvent(_ operation: CommentOperation, seq: Int, author: String) throws -> CommentEvent {
    let data = try JSONEncoder().encode(operation)
    guard var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw SyncFailure.invalid
    }
    fields["seq"] = seq
    fields["createdAt"] = seq
    fields["authorID"] = author
    fields["authorEmail"] = "peer@example.invalid"
    let encoded = try JSONSerialization.data(withJSONObject: fields)
    return try JSONDecoder().decode(CommentEvent.self, from: encoded)
}
