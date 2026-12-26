import Foundation

func checkSharedUndoTree() throws {
    func line(_ text: String, _ depth: Int = 0, replacing row: WorkspaceRow? = nil) -> WorkspaceRow {
        WorkspaceRow(id: row?.id ?? UUID().uuidString, depth: depth, content: [.init(type: .text, text: text)])
    }
    let title = line("회의")
    let agenda = line("안건")
    let schedule = line("일정")
    let mine = line("내가 추가")
    let peer = line("동료가 추가")
    let peerChild = line("동료의 하위 항목", 1)
    let peerEdit = line("새 일정", replacing: schedule)

    // Keep a remote insertion in its gap when undoing my row insertion or move.
    let original = [title, agenda, schedule]
    let added = [title, mine, agenda, schedule]
    let received = [title, mine, peer, peerChild, agenda, peerEdit]
    let undo = try SharedUndoTree.inverse(original, of: added, in: received)
    precondition(undo == [title, peer, peerChild, agenda, peerEdit])
    let moved = [agenda, title, schedule]
    let restored = try SharedUndoTree.inverse(original, of: moved, in: [agenda, title, peerEdit, peer])
    precondition(restored == [title, agenda, peerEdit, peer])
    let changed = try SharedUndoTree.inverse(original, of: added, in: [title, mine, peerChild, agenda, schedule])
    precondition(changed == nil, "내가 만든 부모의 삭제로 동료의 하위 항목이 사라져서는 안 됨")
    let modified = try SharedUndoTree.inverse(original, of: added,
                                               in: [title, line("함께 작성", replacing: mine), agenda, schedule])
    precondition(modified == nil)
    let conflict = try SharedUndoTree.inverse(original, of: moved, in: [title, schedule, agenda, peer])
    precondition(conflict == nil)

    let whole = line("가나다라")
    let head = line("가나", replacing: whole)
    let tail = line("다라")
    let front = line("🌿가나", replacing: whole)
    let back = line("다라🔎", replacing: tail)
    let edited = line("🌿가나다라🔎", replacing: whole)
    let together = try SharedUndoTree.inverse([whole], of: [head, tail], in: [front, back, peer])
    precondition(together == [edited, peer])
    let apart = try SharedUndoTree.inverse([head, tail], of: [whole], in: [edited, peer])
    precondition(apart == [front, back, peer])

    // A disjoint paste can change only the Unicode spelling in one of its rows.
    let composed = line("한")
    let pasted = line("한", replacing: composed)
    let prior = [composed, line("삭제목록")]
    let authored = [pasted, line("목록", replacing: prior[1])]
    let live = [pasted, line("목록🚩", replacing: prior[1])]
    let undone = try SharedUndoTree.inverse(prior, of: authored, in: live)
    precondition(undone?.first?.content.first?.text?.utf8.elementsEqual("한".utf8) == true)
    precondition(undone?.last?.content.first?.text == "삭제목록🚩")
    print("협업 중 행 추가·이동·분할·합치기의 선택적 실행 취소와 다른 사람의 하위 항목 보호 통과")
}
