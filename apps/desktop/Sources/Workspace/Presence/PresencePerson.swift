import AppKit

extension PresencePerson {
    var roleTitle: String { role.flatMap(CollaborationRole.init(rawValue:))?.title ?? "참여자" }
    private static let palette = [0x2563D7, 0xAD328F, 0x027D65, 0x8143C3, 0xB95110, 0x006F9F,
                                  0xC33550, 0x497820, 0x5849C0, 0x965277, 0x167472, 0xA34460]
    private var slot: Int { userID.utf8.reduce(0) { ($0 + Int($1)) % Self.palette.count } }
    var color: NSColor { Self.color(at: slot) }

    func drawBadge(in badge: NSRect, color: NSColor? = nil, initial: String? = nil) {
        let initial = initial ?? self.initial
        (color ?? self.color).setFill()
        NSBezierPath(ovalIn: badge).fill()
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.r6Font(ofSize: 13, weight: .semibold),
                                                    .foregroundColor: NSColor.white]
        let size = initial.size(withAttributes: style)
        let point = NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2)
        initial.draw(at: point, withAttributes: style)
    }

    private static func color(at index: Int) -> NSColor {
        let rgb = palette[index]
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    // Reserve each account's usual color first, then resolve collisions and extra windows in a stable order.
    static func colors(for people: [PresencePerson]) -> [String: NSColor] {
        var used = Set<Int>()
        var result: [String: NSColor] = [:]
        let sorted = people.sorted { ($0.userID, $0.clientID) < ($1.userID, $1.clientID) }
        for person in sorted where used.insert(person.slot).inserted {
            result[person.clientID] = person.color
        }
        for person in sorted where result[person.clientID] == nil {
            if used.count == palette.count { used.removeAll(keepingCapacity: true) }
            let start = person.slot
            for i in 1...palette.count {
                let index = (start + i) % palette.count
                guard used.insert(index).inserted else { continue }
                result[person.clientID] = color(at: index)
                break
            }
        }
        assert(result.count == people.count)
        return result
    }
}

extension PresencePeer {
    var displayRowID: String { location.viewport ?? location.endRowID }

    var person: PresencePerson {
        PresencePerson(clientID: clientID, userID: userID, email: email, role: role)
    }
}

extension WorkspacePresence {
    func tooltip(for badge: PresenceBadge) -> String {
        let person = badge.person
        let duplicate = account?.name == person.name || badges.contains {
            $0.person.userID != person.userID && $0.person.name == person.name
        }
        let label = person.userID == account?.userID ? "내 다른 창" : (duplicate ? person.email : person.name)
        return badge.tooltip(name: label)
    }

    func memberColors() -> [String: NSColor] {
        var result = [String: NSColor]()
        if let account { result[account.userID] = color(for: clientID) }
        for peer in peers where result[peer.userID] == nil {
            result[peer.userID] = color(for: peer.clientID)
        }
        return result
    }

    func name(for peer: PresencePeer) -> String {
        let others = peers.filter { $0.userID == peer.userID }
        let suffix = others.count > 1 ? " " + String((others.firstIndex { $0.clientID == peer.clientID } ?? 0) + 1) : ""
        if account?.userID == peer.userID { return "내 다른 창" + suffix }
        let name = peer.person.name
        var matches = Set(peers.lazy.filter { $0.person.name == name }.map(\.userID))
        if let account, account.name == name { matches.insert(account.userID) }
        guard matches.count > 1 else { return name + suffix }
        if peer.email.count <= 36, account?.email != peer.email,
           !peers.contains(where: { $0.userID != peer.userID && $0.email == peer.email }) {
            return peer.email + suffix
        }
        // Keep the distinction visible even when the follow button truncates the label.
        let number = matches.count { $0 < peer.userID } + 1
        return "#\(number)\(suffix) · \(name)"
    }

    func description(for peer: PresencePeer) -> String {
        let location = peer.location
        var detail = [name(for: peer), peer.email, peer.person.roleTitle, location.activity.title]
        if let viewport = location.viewport.flatMap(rowIndex) { detail.append("화면 \(viewport + 1)행") }
        if let last = rowIndex(location.endRowID) {
            if location.hasSelection, let first = rowIndex(location.rowID) {
                let rows = first < last ? "\(first + 1)–\(last + 1)" : String(last + 1)
                detail.append("\(rows)행 선택")
            } else {
                detail.append("커서 \(last + 1)행")
            }
        }
        if let pointer = location.pointerRowID, pointer != peer.displayRowID, let row = rowIndex(pointer) {
            detail.append("포인터 \(row + 1)행")
        }
        return detail.joined(separator: " · ")
    }
}
