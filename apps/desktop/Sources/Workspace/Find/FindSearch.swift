import CoreGraphics
import Foundation

enum FindTarget: String, CaseIterable, Sendable {
    case all = "모든 유형"
    case body = "본문"
    case comment = "댓글"
    case attachment = "첨부"

    func includes(_ target: FindItem.Target) -> Bool {
        switch (self, target) {
        case (.all, _), (.body, .row), (.comment, .comment), (.attachment, .attachment): true
        default: false
        }
    }
}

enum FindRecovery: String {
    case literal = "정규식 끄기"
    case unfiltered = "검색 옵션 해제"
    case everywhere = "모든 공간에서 찾기"
    case clear = "검색어 지우기"
}

/// A pinned scope follows the active document, but its position belongs to a specific document.
struct FindSearch: Sendable {
    enum Scope: Equatable, Sendable {
        case all
        case current(FindDocumentID?)
    }

    var query = ""
    var options = FindOptions()
    var scope = Scope.all
    var targetType = FindTarget.all
    var selection: FindHit.ID?
    // Keep a bounded page even for a pattern matching every character of a large workspace.
    static let pageSize = 10_000
    var limit = pageSize
    var scroll = NSPoint.zero

    var currentOnly: Bool { scope != .all }
    var hasQuery: Bool { FindMatcher.searchTerm(query, options: options) != nil }
    var hasFilters: Bool { targetType != .all || options != FindOptions() }

    var conditions: Self {
        Self(query: query, options: options, scope: scope, targetType: targetType)
    }

    func inDocument(_ document: FindDocumentID?) -> Self {
        guard currentOnly, scope != .current(document) else { return self }
        var next = conditions
        next.scope = .current(document)
        return next
    }

    func hasSameQuery(as other: Self, ignoringPadding: Bool = false) -> Bool {
        guard currentOnly == other.currentOnly, options == other.options, targetType == other.targetType else {
            return false
        }
        // ICU patterns distinguish composed and decomposed text. Literal search normalizes both.
        if options.regex { return query.utf8.elementsEqual(other.query.utf8) }
        guard ignoringPadding else { return query == other.query }
        return query.trimmingCharacters(in: .whitespacesAndNewlines) ==
            other.query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func items(in source: [FindItem]) -> [FindItem] {
        guard currentOnly || targetType != .all else { return source }
        guard scope != .current(nil) else { return [] }
        var items = [FindItem]()
        for item in source {
            if Task.isCancelled { return [] }
            if case .current(let document) = scope {
                guard item.id.document == document, item.id.target != .title else { continue }
            }
            if targetType.includes(item.id.target) { items.append(item) }
        }
        return items
    }

    func recovery(error: String?) -> FindRecovery {
        if options.regex && error == FindMatcher.invalidPattern { return .literal }
        if hasFilters { return .unfiltered }
        return currentOnly ? .everywhere : .clear
    }

    func recovering(_ action: FindRecovery) -> Self {
        var next = conditions
        switch action {
        case .literal: next.options.regex = false
        case .unfiltered:
            next.options = FindOptions()
            next.targetType = .all
        case .everywhere: next.scope = .all
        case .clear: next.query = ""
        }
        return next
    }

    var summary: String {
        var parts = [currentOnly ? "현재 문서" : "모든 공간"]
        if targetType != .all { parts.append(targetType.rawValue) }
        if options.matchCase { parts.append("대소문자 구분") }
        if options.wholeWord { parts.append("단어 단위 일치") }
        if options.regex { parts.append("정규식") }
        return parts.joined(separator: " · ")
    }
}

/// Search history is local to one window. Recent searches never restore an old cursor.
struct FindHistory {
    private(set) var pins = [FindSearch]()
    private(set) var recent = [FindSearch]()

    func pinIndex(_ search: FindSearch) -> Int? {
        pins.firstIndex { $0.hasSameQuery(as: search, ignoringPadding: true) }
    }

    mutating func toggle(_ search: FindSearch) {
        if let index = pinIndex(search) {
            pins.remove(at: index)
        } else if search.hasQuery && search.scope != .current(nil) {
            pins.append(search)
        }
    }

    mutating func updatePosition(_ search: FindSearch) {
        guard search.scope != .current(nil), let index = pinIndex(search) else { return }
        pins[index] = search
    }

    mutating func record(_ search: FindSearch) {
        guard search.hasQuery, search.scope != .current(nil) else { return }
        recent.removeAll { $0.hasSameQuery(as: search, ignoringPadding: true) }
        recent.insert(search.conditions, at: 0)
        if recent.count > 5 { recent.removeLast() }
        assert(recent.count <= 5)
    }
}
