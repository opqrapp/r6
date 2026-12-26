import Foundation

extension WorkspaceStore {
    static let rankCheck = """
        length(rank) BETWEEN 1 AND 512 AND rank NOT GLOB '*[^0-9a-f]*' AND substr(rank,-1)<>'0'
        """

    // v1/2/3 and v4/5/6 share the same local, synced and account-bound variants.
    // Keep the rows table and foreign keys, including the exact queued sync payloads.
    func migrateRowRanks() throws {
        try db.transaction {
            let version = try db.one("SELECT version FROM workspace") { try $0.number(0) }
            guard (1...6).contains(version) else { throw WorkspaceStoreError.corrupt }
            if version >= 4 { return }
            let invalid = try db.one("""
                SELECT EXISTS(SELECT 1 FROM rows GROUP BY document_id,parent_id
                  HAVING min(position)<>0 OR max(position)<>count(*)-1 OR count(DISTINCT position)<>count(*))
                """) { try $0.number(0) }
            guard invalid == 0 else { throw WorkspaceStoreError.corrupt }
            try db.execute("""
                DROP INDEX IF EXISTS row_order;
                ALTER TABLE rows ADD COLUMN rank TEXT NOT NULL DEFAULT '8' CHECK(\(Self.rankCheck));
                UPDATE rows SET rank=printf('8%016x8',position);
                ALTER TABLE rows DROP COLUMN position;
                CREATE INDEX row_order ON rows(document_id,parent_id,rank);
                UPDATE workspace SET version=version+3;
                """)
            if version != 1 {
                try db.execute("ALTER TABLE sync_pending RENAME COLUMN content_only TO mergeable")
            }
            let _: [Void] = try db.query("PRAGMA foreign_key_check") { _ in throw WorkspaceStoreError.corrupt }
        }
    }
}
