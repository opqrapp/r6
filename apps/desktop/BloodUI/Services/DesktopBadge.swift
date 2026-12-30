import Foundation

// Same per-account defaults as AccountBadge. Leave collaboration identities unchanged.
struct DesktopBadge: Encodable {
    let key: String
    let name: String
    let initial: String
    let slot: Int

    static func clean(_ input: String?) -> String? {
        guard let value = input?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }

    @MainActor init(_ library: WorkspaceLibrary?, defaults: UserDefaults = .standard) {
        guard let library else {
            key = ""
            name = ""
            initial = ""
            slot = 0
            return
        }
        let profile = library.profile
        let api = library.api
        key = "r6.accountBadge." + SyncEvent.hash(api.server + "\0" + profile.userID)
        let saved = defaults.dictionary(forKey: key)?["name"] as? String
        let local = profile.email.prefix { $0 != "@" }
        let fallback = String((local.isEmpty ? profile.email[...] : local).prefix(22))
        name = Self.clean(saved) ?? Self.clean(api.googleProfile?.name) ?? Self.clean(fallback) ?? "나"
        initial = String(name.prefix(1).uppercased().prefix(1))
        slot = profile.userID.utf8.reduce(0) { ($0 + Int($1)) % 12 }
    }
}

extension DesktopService {
    func checkAccount(_ key: String) throws {
        _ = try requireStore()
        guard let library, library.api == api, !key.isEmpty, key == DesktopBadge(library).key else {
            throw WorkspaceIssue("계정이 변경되었습니다. 사용자 메뉴를 다시 열어 주세요.")
        }
    }

    func saveDisplayName(_ data: Data) throws -> Data {
        struct Change: Decodable {
            let key: String
            let name: String
        }
        let change = try JSONDecoder().decode(Change.self, from: data)
        try checkAccount(change.key)
        guard let name = DesktopBadge.clean(change.name) else { throw WorkspaceIssue("표시 이름을 확인하세요.") }
        UserDefaults.standard.set(["name": name], forKey: change.key)
        changed = true
        NotificationCenter.default.post(name: .init("r6.accountBadgeChanged"), object: nil)
        return try JSONEncoder().encode(DesktopBadge(library))
    }
}
