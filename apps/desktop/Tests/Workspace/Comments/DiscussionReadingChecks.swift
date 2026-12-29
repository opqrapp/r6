import Foundation

@MainActor
func checkDiscussionReading() {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    func open(_ workspace: String = "w", _ document: String = "d") -> DiscussionReading {
        DiscussionReading(workspace: workspace, document: document, defaults: defaults)
    }

    let first = open()
    let other = open()
    precondition(first.visibleCount(for: "a", total: 0) == 0)
    precondition(first.visibleCount(for: "a", total: 2) == 2)
    precondition(first.visibleCount(for: "a", total: 90) == 3)
    precondition(first.showMore("a", shown: 3, total: 3) == 3)
    precondition(defaults.persistentDomain(forName: suite)?.isEmpty != false)

    precondition(first.showMore("a", shown: 3, total: 7) == 7)
    precondition(first.visibleCount(for: "a", total: 9) == 7)
    precondition(first.visibleCount(for: "b", total: 9) == 3)
    precondition(open().visibleCount(for: "a", total: 9) == 7)
    precondition(open("w", "different").visibleCount(for: "a", total: 9) == 3)
    precondition(open("other").visibleCount(for: "a", total: 9) == 3)
    precondition(first.showMore("a", shown: 7, total: 45) == 12)
    precondition(first.visibleCount(for: "a", total: 8) == 8)
    precondition(first.visibleCount(for: "a", total: 46) == 12)

    // A stale window can neither rewind another window's prefix nor accidentally
    // advance it to 17 when the local button still says 3.
    precondition(other.showMore("a", shown: 3, total: 45) == 12)
    precondition(other.showMore("b", shown: 3, total: 20) == 8)
    let position = DiscussionReading.Position(id: "discussion-a", distance: -18.5, fallback: 294, resolved: true)
    first.position = position
    let restored = open()
    precondition(restored.position == position)
    precondition(restored.visibleCount(for: "a", total: 45) == 12)
    precondition(restored.visibleCount(for: "b", total: 20) == 8)
    precondition(open("other").position == nil && open("w", "different").position == nil)
    precondition(other.showMore("b", shown: 8, total: 20) == 13)
    precondition(open().position == position)

    restored.position = .init(id: nil, distance: .infinity, fallback: 42)
    precondition(open().position == position)
    restored.position = .init(id: nil, distance: 0, fallback: 88)
    precondition(open().position == .init(id: nil, distance: 0, fallback: 88))
    restored.position = nil
    precondition(open().position == nil && open().visibleCount(for: "b", total: 20) == 13)
    precondition(restored.showMore("large", shown: Int.max.advanced(by: -1), total: .max) == .max)

    let pageState = open("pages")
    func page(_ total: Int, target: Int? = nil, sent: Set<Int> = []) -> DiscussionReading.Page {
        pageState.page(for: "long", total: total, target: target, keepVisible: sent.contains)
    }
    precondition(page(0).shown == 0 && page(3).firstHidden == nil)
    precondition(page(13).prefix == 0..<3 && page(13).firstHidden == 3)
    precondition(page(13, target: 10).prefix == 0..<11 && page(13).shown == 3)
    let exceptional = page(13, sent: [3, 6, 12])
    precondition(exceptional.shown == 6 && exceptional.firstHidden == 4 && exceptional.batchStart == 5)
    precondition(pageState.showMore("long", shown: page(13).batchStart, total: 13) == 8)
    precondition(open("pages").visibleCount(for: "long", total: 13) == 8)
    precondition(page(13).firstHidden == 8 && page(13, sent: [12]).shown == 9)
    precondition(pageState.showMore("long", shown: page(13).batchStart, total: 13) == 13)
    precondition(page(13).firstHidden == nil && page(14).firstHidden == 13)
    precondition(open("pages").visibleCount(for: "long", total: 17) == 13)

    // A damaged preference must not prevent any discussion from opening.
    let saved = defaults.persistentDomain(forName: suite)!
    precondition(saved.count == 1)
    defaults.set(Data([0xff]), forKey: saved.keys.first!)
    precondition(open().visibleCount(for: "a", total: 90) == 3)
    print("토의 첫 세 글, 다섯 글씩 펼치기, 문서별 위치와 여러 창의 읽기 범위 복원 통과")
}
