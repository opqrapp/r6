import Foundation

struct PresencePerson: Equatable {
    let clientID: String
    let userID: String
    let email: String
    let role: String?

    var name: String {
        let local = email.prefix { $0 != "@" }
        return String((local.isEmpty ? email[...] : local).prefix(22))
    }

    var initial: String { String(name.prefix(1)).uppercased() }
}

/// A badge represents one account. Only a live window can be followed.
struct PresenceBadge: Equatable {
    let person: PresencePerson
    let openedAt: Int64?
    var live: Bool { !person.clientID.isEmpty }
    var clientID: String? { live ? person.clientID : nil }

    // Both inputs have a stable order: client ID for windows, newest first for views.
    static func merge(windows: [(person: PresencePerson, idle: Bool)],
                      viewers: [DocumentViewer], excluding user: String) -> [Self] {
        assert(windows.count <= 128 && viewers.count <= DocumentViewer.limit)
        var latest: [String: Int64] = [:]
        for viewer in viewers { latest[viewer.userID] = viewer.openedAt }
        var seen = Set<String>()
        var active: [String: PresencePerson] = [:]
        for window in windows where !window.idle && active[window.person.userID] == nil {
            active[window.person.userID] = window.person
        }
        var result: [Self] = []
        for window in windows where seen.insert(window.person.userID).inserted {
            let person = active[window.person.userID] ?? window.person
            result.append(Self(person: person, openedAt: latest[person.userID]))
        }
        for viewer in viewers where viewer.userID != user && seen.insert(viewer.userID).inserted {
            let person = PresencePerson(clientID: "", userID: viewer.userID, email: viewer.email, role: nil)
            result.append(Self(person: person, openedAt: viewer.openedAt))
        }
        assert(Set(result.map(\.person.userID)).count == result.count)
        return result
    }

    func tooltip(name: String, now: Date = Date()) -> String {
        let view = openedAt.map { Self.time($0, now: now) + " 열람" }
        if live {
            let hint = [view, "클릭하여 따라가기"].compactMap { $0 }.joined(separator: " · ")
            return "\(name) · 지금 참여 중\n\(hint)"
        }
        return [name, view].compactMap { $0 }.joined(separator: " · ")
    }

    private static func time(_ seconds: Int64, now: Date) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let elapsed = now.timeIntervalSince(date)
        if elapsed < 60 { return "방금" }
        if elapsed < 3600 { return "\(Int(elapsed / 60))분 전" }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(elapsed / 3600))시간 전" }
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day
        let prefix = days == 1 ? "어제" : "\(calendar.component(.month, from: date))월 \(calendar.component(.day, from: date))일"
        let hour = calendar.component(.hour, from: date)
        let period = hour < 12 ? "오전" : "오후"
        return "\(prefix) \(period) \((hour + 11) % 12 + 1)시 \(calendar.component(.minute, from: date))분"
    }
}
