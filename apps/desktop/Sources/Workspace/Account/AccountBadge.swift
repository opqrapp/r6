import AppKit

/// A local display name never changes the identity used for collaboration.
struct AccountBadge: Equatable {
    static let changed = Notification.Name("r6.accountBadgeChanged")
    let person: PresencePerson
    let name: String
    let picture: GoogleProfilePicture?
    let key: String
    var initial: String { String(name.prefix(1).uppercased().prefix(1)) }

    init(profile: AccountProfile, server: String, google: GoogleProfile? = nil, defaults: UserDefaults = .standard) {
        let account = SyncEvent.hash(server + "\0" + profile.userID)
        key = "r6.accountBadge." + account
        let person = PresencePerson(clientID: "", userID: profile.userID, email: profile.email, role: nil)
        self.person = person
        let saved = defaults.dictionary(forKey: key)
        name = Self.displayName(saved?["name"] as? String) ?? Self.displayName(google?.name)
            ?? Self.displayName(person.name) ?? "나"
        picture = google?.picture.flatMap(GoogleProfilePicture.init)
    }

    private static func displayName(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    func save(name: String, defaults: UserDefaults = .standard) {
        guard let name = Self.displayName(name) else { return }
        defaults.set(["name": name], forKey: key)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    @MainActor func draw(in rect: NSRect, photo: NSImage?) {
        guard let photo else {
            person.drawBadge(in: rect, initial: initial)
            return
        }
        let side = min(photo.size.width, photo.size.height)
        let crop = NSRect(x: (photo.size.width - side) / 2, y: (photo.size.height - side) / 2,
                          width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(ovalIn: rect).addClip()
        photo.draw(in: rect, from: crop, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
