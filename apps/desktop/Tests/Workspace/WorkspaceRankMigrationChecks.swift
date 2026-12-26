import Foundation

@MainActor
func checkWorkspaceRankMigration() throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(component: "첨부.txt")
    try Data("원본".utf8).write(to: file)
    for version in 1...3 {
        let url = directory.appending(component: "버전\(version).r6workspace")
        let source = try WorkspaceStore(url: url, create: true)
        let asset = try source.importAsset(file)
        let rows = [
            WorkspaceRow(depth: 0, content: [.init(type: .text, text: "가")]),
            WorkspaceRow(depth: 1, content: [.init(type: .file, assetID: asset)]),
            WorkspaceStore.blankRow()
        ]
        let document = try source.create(.document, name: "목록", parent: nil, rows: rows)
        if version != 1 {
            let account = WorkspaceAccount(userID: "사용자", organizationID: "팀", localOnly: false)
            try source.enableSync(server: AppChannel.dev.server, workspace: source.id,
                                  publish: true, account: version == 3 ? account : nil)
        }
        let binding = try source.syncBinding()
        let payload = try source.pendingSync()
        // Recreate the old columns while retaining real foreign keys and sync metadata.
        try source.db.transaction {
            try source.db.execute("""
                DROP INDEX row_order;
                ALTER TABLE rows ADD COLUMN position INTEGER NOT NULL DEFAULT 0 CHECK(position>=0);
                ALTER TABLE rows DROP COLUMN rank;
                CREATE INDEX row_order ON rows(document_id,parent_id,position);
                """)
            if version != 1 {
                try source.db.execute("ALTER TABLE sync_pending RENAME COLUMN mergeable TO content_only")
            }
            try source.db.run("UPDATE workspace SET version=?", [String(version)])
        }

        // Duplicate positions must fail without modifying the old format.
        let before = try WorkspaceStore.connection(at: source.url)
        precondition(before == binding)
        do {
            _ = try WorkspaceStore(url: url, create: false)
            preconditionFailure("중복 순번 변환 허용")
        } catch WorkspaceStoreError.corrupt {}
        let unchanged = try source.db.one("SELECT version FROM workspace") { try $0.number(0) }
        precondition(unchanged == version)
        try source.db.run("UPDATE rows SET position=1 WHERE id=?", [rows[2].id])

        let migrated = try WorkspaceStore(url: url, create: false)
        let format = try migrated.db.one("SELECT version FROM workspace") { try $0.number(0) }
        let snapshot = try migrated.load(document.id)
        let ranks = try migrated.db.query("SELECT rank FROM rows ORDER BY parent_id,rank") { try $0.string(0) }
        precondition(format == version + 3 && snapshot.revision == document.revision && snapshot.rows == rows)
        precondition(ranks == [RowRank.legacy(0), RowRank.legacy(1), RowRank.legacy(0)])
        let restored = try WorkspaceStore.connection(at: source.url)
        let pending = try migrated.pendingSync()
        precondition(restored == binding && pending == payload)
        if version != 1 {
            let seed = try migrated.db.one("SELECT mergeable FROM sync_pending") { try $0.number(0) }
            precondition(seed == 0)
        }
        let reopened = try WorkspaceStore(url: url, create: false)
        let revision = try reopened.save(document.id, revision: snapshot.revision, rows: snapshot.rows)
        precondition(revision == snapshot.revision)
        try reopened.db.run("UPDATE rows SET rank=? WHERE id=?", [ranks[0], rows[2].id])
        do {
            _ = try reopened.load(document.id)
            preconditionFailure("같은 부모 아래 중복 순서 키 허용")
        } catch WorkspaceStoreError.corrupt {}
    }
    print("워크스페이스 1~3 순서 키 변환, 원본·참조·대기열 보존과 재열기 통과")
}
