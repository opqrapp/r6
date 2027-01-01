package catalog

import "context"

const viewCutoff = "unixepoch('now','-28 days')"

// Replace the one row per person on each open. A monotonic sequence keeps
// opens on opposite sides of an invitation distinct even in the same second.
// The triggers also run if an older server revokes or grants access.
const documentViews = `
CREATE TABLE IF NOT EXISTS document_views (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id),
    document TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id),
    opened_at INTEGER NOT NULL,
    UNIQUE(workspace_id,document,user_id)
) STRICT;
CREATE INDEX IF NOT EXISTS view_expiry ON document_views(opened_at);
CREATE INDEX IF NOT EXISTS views_by_user ON document_views(user_id,workspace_id);
CREATE TABLE IF NOT EXISTS view_starts (
    scope TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id),
    after_seq INTEGER NOT NULL,
    PRIMARY KEY(scope,user_id)
) STRICT;

CREATE TRIGGER IF NOT EXISTS start_grant_views AFTER INSERT ON grants BEGIN
    INSERT INTO view_starts SELECT 'grant:'||NEW.id,NEW.user_id,seq
        FROM document_views ORDER BY seq DESC LIMIT 1;
END;
CREATE TRIGGER IF NOT EXISTS start_member_views AFTER INSERT ON memberships
WHEN EXISTS(SELECT 1 FROM workspaces WHERE organization_id=NEW.organization_id) BEGIN
    INSERT INTO view_starts SELECT 'org:'||NEW.organization_id,NEW.user_id,seq
        FROM document_views ORDER BY seq DESC LIMIT 1;
END;
CREATE TRIGGER IF NOT EXISTS revoke_grant_views AFTER DELETE ON grants BEGIN
    DELETE FROM view_starts WHERE scope='grant:'||OLD.id AND user_id=OLD.user_id;
    DELETE FROM document_views WHERE workspace_id=OLD.workspace_id AND user_id=OLD.user_id
        AND (OLD.document='' OR document=OLD.document);
END;
CREATE TRIGGER IF NOT EXISTS revoke_member_views AFTER DELETE ON memberships BEGIN
    DELETE FROM view_starts WHERE scope='org:'||OLD.organization_id AND user_id=OLD.user_id;
    DELETE FROM document_views WHERE user_id=OLD.user_id AND workspace_id IN
        (SELECT id FROM workspaces WHERE organization_id=OLD.organization_id);
END;
CREATE TRIGGER IF NOT EXISTS expire_document_views AFTER INSERT ON document_views BEGIN
    DELETE FROM document_views WHERE seq IN (SELECT seq FROM document_views
        WHERE opened_at<=` + viewCutoff + ` ORDER BY opened_at LIMIT 128);
END;`

type DocumentViewer struct {
	UserID   string `json:"userID"`
	Email    string `json:"email"`
	OpenedAt int64  `json:"openedAt"`
}

// The caller holds the workspace read lock from document authorization through this query.
func (s *Store) DocumentViewers(ctx context.Context, ws Workspace, document, user string, opened bool) ([]DocumentViewer, error) {
	if opened {
		var shared bool
		err := s.db.QueryRowContext(ctx, collaboratorRoster+`
            SELECT EXISTS(SELECT 1 FROM roster WHERE user_id<>?3)`, ws.SourceID, document, user).Scan(&shared)
		if err != nil {
			return nil, err
		}
		if shared {
			_, err = s.db.ExecContext(ctx, `INSERT OR REPLACE INTO document_views(workspace_id,document,user_id,opened_at)
                VALUES(?,?,?,unixepoch())`, ws.SourceID, document, user)
			if err != nil {
				return nil, err
			}
		}
	}
	if ws.Role != "owner" && ws.Role != "editor" {
		return nil, nil
	}
	rows, err := s.db.QueryContext(ctx, visibleRoster+`
        SELECT u.id,`+publicEmail+`,v.opened_at
        FROM document_views v JOIN users u ON u.id=v.user_id JOIN roster r ON r.user_id=v.user_id
        WHERE v.workspace_id=?1 AND v.document=?2 AND v.user_id<>?3
          AND v.opened_at>`+viewCutoff+`
          AND v.seq>(SELECT coalesce(s.after_seq,0) FROM roster me LEFT JOIN view_starts s
              ON s.scope=me.scope AND s.user_id=me.user_id WHERE me.user_id=?3 AND me.role IN ('owner','editor'))
        ORDER BY v.opened_at DESC,v.user_id LIMIT 128`, ws.SourceID, document, user, user)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	viewers := []DocumentViewer{}
	for rows.Next() {
		var viewer DocumentViewer
		if err := rows.Scan(&viewer.UserID, &viewer.Email, &viewer.OpenedAt); err != nil {
			return nil, err
		}
		viewers = append(viewers, viewer)
	}
	return viewers, rows.Err()
}
