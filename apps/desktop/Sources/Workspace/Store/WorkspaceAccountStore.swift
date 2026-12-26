import Foundation

extension WorkspaceStore {
    /// Read only connection metadata until the active session has been authorized.
    static func connection(at url: URL, matching localID: String? = nil) throws -> SyncBinding? {
        let root = try packageRoot(at: url)
        guard try isDirectory(root) else { throw WorkspaceStoreError.corrupt }
        let db = try WorkspaceSQL(url: root.appending(component: "workspace.sqlite"), create: false)
        return try db.transaction(write: false) {
            if let localID {
                let id = try db.one("SELECT id FROM workspace") { try $0.string(0) }
                guard id == localID else { throw WorkspaceStoreError.conflict }
            }
            return try readBinding(db)
        }
    }

    static func readBinding(_ db: WorkspaceSQL) throws -> SyncBinding? {
        let version = try db.one("SELECT version FROM workspace") { try $0.number(0) }
        if version == 1 || version == 4 { return nil }
        guard [2, 3, 5, 6].contains(version) else { throw WorkspaceStoreError.corrupt }
        var account: WorkspaceAccount? = (version == 3 || version == 6) ? try db.one(
            "SELECT user_id,organization_id,local_only FROM account_binding"
        ) {
            try WorkspaceAccount(userID: $0.string(0), organizationID: $0.string(1),
                                 localOnly: $0.number(2) != 0)
        } : nil
        if account != nil, try hasDocumentScope(db) {
            let document = try db.one("SELECT document FROM document_scope") { try $0.string(0) }
            guard UUID(uuidString: document)?.uuidString == document else { throw WorkspaceStoreError.corrupt }
            account?.documentID = document
        }
        return try db.one("SELECT server,workspace FROM sync_state") {
            try SyncBinding(server: $0.string(0), workspace: $0.string(1), account: account)
        }
    }

    static func hasDocumentScope(_ db: WorkspaceSQL) throws -> Bool {
        try db.one("SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='document_scope')") {
            try $0.number(0) == 1
        }
    }

    func installAccount(_ account: WorkspaceAccount) throws {
        guard !account.userID.isEmpty, !account.organizationID.isEmpty else { throw SyncFailure.invalid }
        try db.execute("""
            CREATE TABLE account_binding (
                user_id TEXT NOT NULL, organization_id TEXT NOT NULL,
                local_only INTEGER NOT NULL CHECK(local_only IN (0,1))
            ) STRICT;
            UPDATE workspace SET version=6;
            """)
        try db.run("INSERT INTO account_binding VALUES(?,?,?)",
                   [account.userID, account.organizationID, account.localOnly ? "1" : "0"])
        if let document = account.documentID {
            guard !account.localOnly, UUID(uuidString: document)?.uuidString == document else {
                throw SyncFailure.invalid
            }
            try db.execute("CREATE TABLE document_scope(document TEXT PRIMARY KEY) STRICT;")
            try db.run("INSERT INTO document_scope VALUES(?)", [document])
        }
    }

    // v2 has no account. Retain the exact outbox, receipts and cursor, even on failure.
    func migrateAccount(api: AccountAPI, workspace: AccountWorkspace) throws {
        try db.transaction {
            guard let old = try Self.readBinding(db), old.account == nil,
                  old.server == api.server, old.workspace == workspace.id,
                  workspace.published, workspace.canMigrateLocalV2 else {
                throw WorkspaceIssue("기존 동기화 사본에 지정된 계정과 조직을 확인하세요.")
            }
            try installAccount(WorkspaceAccount(userID: api.userID, organizationID: workspace.organizationID,
                                                localOnly: false))
        }
    }
}
