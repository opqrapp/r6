import Foundation

func checkRecomposedCommentAnchors() {
    let id = UUID().uuidString
    func capture(_ text: String, after prefix: String, length: Int = 1) -> CommentSegment {
        let range = NSRange(location: prefix.utf16.count, length: length)
        return CommentSegment.capture(rowID: id, text: text, range: range)!
    }

    // Normalization outside the 16-character prefix shifts the first of two identical contexts.
    let left = "0123456789abcdef"
    let right = "abcdefghijklmnop"
    let copy = left + "표" + right
    for (old, new) in [("각", "각"), ("각", "각"), ("é", "e\u{301}"), ("e\u{301}", "é"),
                       ("일정", "일정"), ("이름: e\u{301}", "이름: e\u{301}")] {
        let part = capture(old + copy + " / " + copy, after: old + left)
        let position = NSRange(location: new.utf16.count + left.utf16.count, length: 1)
        precondition(part.range(in: new + copy + " / " + copy) == position)
        precondition(part.range(in: new + left + right + " / " + copy) == nil)
        let pasted = new + left + right
        precondition(part.range(in: pasted + "표" + right + " / " + copy)?.location == pasted.utf16.count)
    }

    let short = capture("계획 일정일정 확인", after: "계획 ", length: 2)
    precondition(short.range(in: "계획 일정 확인") == NSRange(location: 3, length: 2))

    let repeatedEnd = "éabcdefghijklmno"
    let adjacent = left + "é" + repeatedEnd
    let originalPair = capture("각" + adjacent + " / " + adjacent, after: "각" + left)
    for lead in ["각", "각"] {
        let joined = lead + left + repeatedEnd
        precondition(originalPair.range(in: joined + " / " + adjacent) == nil)
        let pasted = joined + "é" + repeatedEnd + " / " + adjacent
        precondition(originalPair.range(in: pasted)?.location == joined.utf16.count)
    }

    let end = "é끝"
    let before = left + "é" + end + " / " + left
    let last = capture(before + "é" + end, after: before)
    precondition(last.range(in: before + end + "é" + end)?.location == (before + end).utf16.count)
    let emoji = "éabcdefghijklmn👩"
    let changed = capture(left + "é" + emoji, after: left)
    precondition(changed.range(in: left + emoji + "\u{200D}💻")?.location == left.utf16.count)

    // The two possible canonical lengths point at different copies.
    let mixed = String(repeating: "e\u{301}", count: 16) + String(repeating: "é", count: 17)
    let lead = String(repeating: "é", count: 33)
    let conflict = capture(lead + copy + copy, after: lead + copy + left)
    precondition(conflict.range(in: mixed + copy + copy) == nil)
}
