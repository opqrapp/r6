import Foundation

/// A window reads one snapshot per document. Only explicit “더 보기” actions
/// advance a prefix. Searching for a reply must not change that preference.
@MainActor
final class DiscussionReading {
    struct Position: Codable, Equatable {
        let id: String?
        let distance: CGFloat
        let fallback: CGFloat
        var resolved = false

        fileprivate var isValid: Bool {
            distance.isFinite && fallback.isFinite && fallback >= 0 && (id?.utf8.count ?? 0) <= 160
        }
    }

    private struct Expansion: Codable {
        let thread: String
        let count: Int
    }

    private struct Record: Codable {
        let workspace: String
        let document: String
        var position: Position?
        var expansions = [Expansion]()
    }

    let workspace: String
    let document: String
    nonisolated static let initial = 3
    nonisolated static let batch = 5
    private let defaults: UserDefaults
    private static let key = "r6.discussion.reading.1"
    private static let documentLimit = 64
    private static let threadLimit = 128
    private static let byteLimit = 2_000_000
    private var counts = [String: Int]()
    private var savedPosition: Position?

    init(workspace: String, document: String, defaults: UserDefaults = .standard) {
        self.workspace = workspace
        self.document = document
        self.defaults = defaults
        if let record = records().first(where: matches) { load(record) }
    }

    var position: Position? {
        get { savedPosition }
        set {
            guard newValue != savedPosition, newValue?.isValid != false else { return }
            update { $0.position = newValue }
        }
    }

    func visibleCount(for thread: String, total: Int) -> Int {
        min(max(0, total), counts[thread] ?? Self.initial)
    }

    struct Page {
        let prefix: Range<Int>
        let extra: [Int]
        let firstHidden: Int?
        let batchStart: Int
        var shown: Int { prefix.count + extra.count }
    }

    // Search and inbox targets are temporary. Keep recent submissions and failed
    // deliveries actionable below the gap without charging them to the next batch.
    func page(for thread: String, total: Int, target: Int?, keepVisible: (Int) -> Bool) -> Page {
        var count = visibleCount(for: thread, total: total)
        if let target, (0..<total).contains(target) { count = max(count, target + 1) }
        var extra = [Int]()
        var first: Int?
        var start = count
        for index in count..<total {
            if keepVisible(index) {
                extra.append(index)
                if index - start < Self.batch { start += 1 }
            } else if first == nil { first = index }
        }
        return Page(prefix: 0..<count, extra: extra, firstHidden: first, batchStart: start)
    }

    @discardableResult
    func showMore(_ thread: String, shown: Int, total: Int) -> Int {
        let visible = visibleCount(for: thread, total: total)
        guard shown >= Self.initial, shown < total, visible < total, !thread.isEmpty,
              thread.utf8.count <= 128 else { return visible }
        let (next, overflow) = shown.addingReportingOverflow(Self.batch)
        let requested = overflow ? total : min(next, total)
        update { record in
            let latest = record.expansions.first { $0.thread == thread }?.count ?? Self.initial
            let count = max(latest, visible, requested)
            record.expansions.removeAll { $0.thread == thread }
            record.expansions.insert(Expansion(thread: thread, count: count), at: 0)
            if record.expansions.count > Self.threadLimit { record.expansions.removeLast() }
        }
        return visibleCount(for: thread, total: total)
    }

    private func load(_ record: Record) {
        assert(matches(record))
        savedPosition = record.position
        counts = Dictionary(record.expansions.map { ($0.thread, $0.count) }, uniquingKeysWith: max)
        assert(counts.count <= Self.threadLimit)
    }

    private func matches(_ record: Record) -> Bool {
        record.workspace == workspace && record.document == document
    }

    private func records() -> [Record] {
        guard let data = defaults.data(forKey: Self.key), data.count <= Self.byteLimit,
              let saved = try? PropertyListDecoder().decode([Record].self, from: data),
              saved.count <= Self.documentLimit else { return [] }
        return saved.filter {
            $0.position?.isValid != false && $0.expansions.count <= Self.threadLimit &&
                $0.expansions.allSatisfy { $0.count > Self.initial && $0.thread.utf8.count <= 128 }
        }
    }

    // Another window may have expanded more replies since this view was built.
    // Merge just the requested change, keeping the most recently written documents.
    private func update(_ change: (inout Record) -> Void) {
        var saved = records()
        var current = saved.first(where: matches) ?? Record(workspace: workspace, document: document)
        change(&current)
        saved.removeAll(where: matches)
        saved.insert(current, at: 0)
        if saved.count > Self.documentLimit { saved.removeLast() }
        guard let data = try? PropertyListEncoder().encode(saved), data.count <= Self.byteLimit else {
            assertionFailure("Invalid discussion reading state")
            return
        }
        defaults.set(data, forKey: Self.key)
        load(current)
    }
}
