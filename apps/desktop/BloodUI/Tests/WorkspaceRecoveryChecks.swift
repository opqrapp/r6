#if R6_BLOOD_TESTS
import Foundation

extension ServiceChecks {
    func checkRecoveryCopies(_ fixture: WorkspaceStore) throws {
        let root = fixture.url.deletingLastPathComponent()
        let api = AccountAPI(server: "http://127.0.0.1:8787", userID: UUID().uuidString, sessionToken: "")
        let group = AccountOrganization(id: UUID().uuidString, name: "복구 검사", role: "admin")
        let profile = AccountProfile(userID: api.userID, email: "test@example.invalid",
                                     personalOrganizationID: group.id, organizations: [group])
        let library = try WorkspaceLibrary(api: api, profile: profile, offline: true, applicationSupport: root)
        let account = WorkspaceAccount(userID: api.userID, organizationID: group.id, localOnly: false)
        let binding = SyncBinding(server: api.server, workspace: UUID().uuidString, account: account)
        func make(_ title: String, recovery: Bool) throws -> BackgroundSpace {
            let path = root.appending(component: title + ".r6workspace").path
            let url = try WorkspaceAdministration.recoveryDestination(path)
            let store = try WorkspaceStore(url: url, create: true)
            try store.enableSync(server: api.server, workspace: binding.workspace, publish: false, account: account)
            try library.remember(WorkspaceCopy(name: title, path: url.path, localID: store.id,
                                               organizationID: group.id, requestID: UUID().uuidString,
                                               remoteID: binding.workspace, isDefault: !recovery, isRecovery: recovery))
            let open = try OpenWorkspace(store: store, lease: WorkspaceLease(url: url), binding: binding)
            return BackgroundSpace(workspace: open, tabs: TabStore(), worker: nil, drafts: nil, comments: nil)
        }
        let primary = try make("원본", recovery: false)
        let source = primary.workspace.store
        let doc = try source.create(.document, name: "로컬 편집", parent: nil)
        let pending = try source.pendingSync()
        try check(pending != nil)
        let copy = try make("서버 사본", recovery: true)
        try primary.validate(in: library)
        try copy.validate(in: library)
        try check(library.personalDefault?.copy?.localID == source.id)
        try check(library.displayName(for: copy.workspace.store.url) == "서버 사본 (비교용 사본)")
        try check(library.choices.count == 1 && library.copies.count == 2)
        try check(source.pendingSync() == pending && source.entries().contains(doc))
        try check(copy.workspace.store.entries().isEmpty)
        let nested = source.url.appending(component: "사본.r6workspace")
        for path in [source.url.path, copy.workspace.store.url.path, nested.path, "잘못된 경로.r6workspace",
                     root.appending(component: "사본.r6").path] {
            try check((try? WorkspaceAdministration.recoveryDestination(path)) == nil)
        }
        try call(643, success: false)
    }
}
#endif
