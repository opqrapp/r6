import AppKit

@MainActor
protocol AuthPrompt: AnyObject {
    var action: (() -> Void)? { get set }
    var cancel: (() -> Void)? { get set }
    func show()
    func hide()
    func update(_ message: String, busy: Bool, cancellable: Bool, local: Bool)
}

/// Authentication gates both document types. A revoked session can only unlock its own open editors.
@MainActor
final class AuthSession {
    private let server: String
    private let keychain: AuthKeychain
    private let recentUserKey: String
    private var restored = false
    private var usesLocalAccount = false
    private(set) var restarting = false
    private var loggingOut = false
    private var operation: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var lockedUserID: String?
    private var expiresAt = Date.distantPast
    private var active: AccountAPI?

    var api: AccountAPI? { expiresAt > Date() ? active : nil }
    var isAuthenticated: Bool { api != nil }
    var changingAccount: Bool { operation != nil || loggingOut }
    private(set) var profile: AccountProfile?
    private(set) var isOffline = false
    var hasOpenEditors: (() -> Bool)?
    var onLogin: (() -> Void)?
    var onLock: (() -> Void)?
    var onCancel: (() -> Void)?

    private let makePrompt: @MainActor () -> any AuthPrompt
    private lazy var panel: any AuthPrompt = {
        let panel = makePrompt()
        panel.action = { [weak self] in self?.signIn() }
        panel.cancel = { [weak self] in self?.cancelLogin() }
        return panel
    }()

    private func updatePrompt(_ message: String, busy: Bool = false, cancellable: Bool = true, local: Bool = false) {
        panel.update(message, busy: busy, cancellable: cancellable, local: local)
    }

    init(makePrompt: @escaping @MainActor () -> any AuthPrompt) {
        self.makePrompt = makePrompt
        server = AppChannel.current.server
        keychain = AuthKeychain(server: server)
        recentUserKey = "r6.activeAccount." + server
        NotificationCenter.default.addObserver(self, selector: #selector(checkDeadline),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func checkDeadline() {
        if let active, expiresAt <= Date() { expire(active) }
    }

    func showLogin() {
        guard !restarting, !isAuthenticated, !changingAccount else { return }
        if let active { expire(active); return }
        guard !restored else { panel.show(); return }
        restored = true
        guard let userID = UserDefaults.standard.string(forKey: recentUserKey) else {
            guard WorktreeProfile.current?.isSync == false else { panel.show(); return }
            usesLocalAccount = true
            signIn()
            return
        }
        panel.show()
        updatePrompt("로그인 정보를 확인하고 있습니다.", busy: true)
        operation = Task {
            do {
                guard let saved = try await keychain.read(userID) else { throw AccountError.authentication }
                try await open(saved.credentials, cached: saved.profile)
            } catch {
                guard !Task.isCancelled else { return }
                if (error as? AccountError) == .authentication {
                    UserDefaults.standard.removeObject(forKey: recentUserKey)
                }
                failed(error)
            }
        }
    }

    private func signIn() {
        guard !restarting, !changingAccount, active == nil else { return }
        updatePrompt(usesLocalAccount ? "로컬 개발 계정을 열고 있습니다." : "브라우저에서 Google 계정을 선택하세요.", busy: true)
        operation = Task {
            do {
                let credentials: AccountCredentials
                if usesLocalAccount {
                    let data = try await AccountHTTP.send("POST", server: server, path: "auth/worktree")
                    credentials = try AccountHTTP.decode(AccountCredentials.self, from: data)
                } else {
                    credentials = try await GoogleLogin().authenticate(server: server)
                }
                try await open(credentials, cached: nil)
            } catch {
                guard !Task.isCancelled else { return }
                failed(error)
                if usesLocalAccount { panel.show() }
            }
        }
    }

    private func cancelLogin() {
        guard let operation else { return }
        operation.cancel()
        self.operation = nil
        updatePrompt("로그인을 취소했습니다.", local: usesLocalAccount)
        onCancel?()
    }

    private func failed(_ error: Error) {
        if error is CancellationError {
            cancelLogin()
            return
        }
        operation = nil
        updatePrompt(error.localizedDescription, local: usesLocalAccount)
    }

    private func open(_ credentials: AccountCredentials, cached: AccountProfile?) async throws {
        try Task.checkCancellation()
        let userID = credentials.userID
        guard credentials.expiresAt > Date() else { throw AccountError.authentication }
        var next = AccountAPI(server: server, userID: userID, sessionToken: credentials.sessionToken,
                              googleProfile: credentials.googleProfile)
        guard lockedUserID == nil || lockedUserID == userID else {
            Task { try? await next.logout() }
            throw AccountError.differentUser
        }

        let account: AccountProfile
        var offline = false
        do { account = try await next.me() }
        catch let error as URLError {
            guard let cached, Self.connectionLost(error) else { throw error }
            account = cached
            offline = true
        }
        try Task.checkCancellation()
        if !usesLocalAccount, cached != account {
            try await keychain.save(SavedAccount(credentials: credentials, profile: account))
            try Task.checkCancellation()
        }
        guard credentials.expiresAt > Date() else { throw AccountError.authentication }
        if !usesLocalAccount { UserDefaults.standard.set(userID, forKey: recentUserKey) }
        next.onProfile = { [weak self] api, profile in
            try await self?.refresh(api, account: profile)
        }
        next.onUnauthorized = { [weak self] api in self?.expire(api) }
        active = next
        expiresAt = credentials.expiresAt
        profile = account
        isOffline = offline
        lockedUserID = nil
        operation = nil
        scheduleExpiry(next, deadline: expiresAt)
        panel.hide()
        onLogin?()
    }

    private func refresh(_ api: AccountAPI, account: AccountProfile) async throws {
        guard let current = self.api, current == api else { throw CancellationError() }
        guard account.userID == current.userID else { throw AccountError.invalid }
        isOffline = false
        guard profile != account else { return }
        profile = account
        guard !usesLocalAccount else { return }
        // Never restore a stale membership snapshot if persisting the new one fails.
        UserDefaults.standard.removeObject(forKey: recentUserKey)
        // Membership refreshes do not include the Google profile returned at sign-in.
        let credentials = AccountCredentials(userID: current.userID, sessionToken: current.sessionToken,
                                             expiresAt: expiresAt, googleProfile: current.googleProfile)
        try await keychain.save(SavedAccount(credentials: credentials, profile: account))
        guard self.api == api else { throw CancellationError() }
        UserDefaults.standard.set(api.userID, forKey: recentUserKey)
    }

    static func connectionLost(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost,
             .cannotFindHost, .dnsLookupFailed, .timedOut: true
        default: false
        }
    }

    private func scheduleExpiry(_ current: AccountAPI, deadline: Date) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            while !Task.isCancelled {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else {
                    self?.expire(current)
                    return
                }
                do { try await Task.sleep(for: .seconds(min(remaining, 60))) }
                catch { return }
            }
        }
    }

    private func forget() {
        expiry?.cancel()
        expiry = nil
        active = nil
        profile = nil
        isOffline = false
        UserDefaults.standard.removeObject(forKey: recentUserKey)
    }

    func expire(_ api: AccountAPI) {
        guard active == api else { return }
        lockedUserID = hasOpenEditors?() == true ? api.userID : nil
        forget()
        onLock?()
        let message = lockedUserID == nil || usesLocalAccount ? "세션이 만료되었습니다. 다시 로그인하세요."
            : "세션이 만료되었습니다. 같은 Google 계정으로 다시 로그인하세요."
        updatePrompt(message, local: usesLocalAccount)
        panel.show()
    }

    // Keep the original server's saved session intact for the next visit.
    func prepareForRestart() {
        restarting = true
        operation?.cancel()
        expiry?.cancel()
        active = nil
        profile = nil
        panel.hide()
    }

    func logout() {
        guard let previous = active else { return }
        let removeSavedAccount = !usesLocalAccount
        loggingOut = true
        usesLocalAccount = false
        forget()
        lockedUserID = nil
        updatePrompt("로그아웃하는 중입니다.", busy: true, cancellable: false)
        panel.show()
        Task {
            var warning = ""
            if removeSavedAccount {
                do { try await keychain.remove(previous.userID) }
                catch { warning = error.localizedDescription }
            }
            loggingOut = false
            updatePrompt(warning)
            do { try await previous.logout() }
            catch AccountError.authentication {}
            catch {
                if active == nil, operation == nil {
                    updatePrompt(warning + "이 Mac에서 로그아웃했습니다. 서버에서의 세션 종료는 확인하지 못했습니다.")
                }
            }
        }
    }
}
