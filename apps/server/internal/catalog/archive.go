package catalog

import "context"

// Preserve registration receipts and the original event history. Neither an old
// PATCH nor a registration retry may reopen a permanently retired workspace.
const archiveSchema = `
CREATE TABLE IF NOT EXISTS purged_workspaces (
 id TEXT PRIMARY KEY REFERENCES workspaces(id)
) STRICT;
CREATE TRIGGER IF NOT EXISTS prevent_workspace_revival
 BEFORE UPDATE ON workspace_metadata
 WHEN EXISTS(SELECT 1 FROM purged_workspaces WHERE id=OLD.workspace_id)
 BEGIN SELECT RAISE(ABORT,'retired workspace'); END;`

func (s *Store) ArchiveWorkspace(ctx context.Context, user, id string) (Workspace, error) {
	return scanWorkspace(s.db.QueryRowContext(ctx, accessible+" AND a.id=? AND a.document=''", user, id))
}

func (s *Store) PurgeWorkspace(ctx context.Context, user string, ws Workspace) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var id string
	if err = tx.QueryRowContext(ctx, `INSERT INTO purged_workspaces
 SELECT w.id FROM workspaces w JOIN memberships m ON w.organization_id=m.organization_id
 JOIN workspace_metadata d ON d.workspace_id=w.id
 WHERE w.id=? AND m.user_id=? AND m.role='admin' AND d.deleted=1 AND d.revision=?
 AND w.request_id<>? RETURNING id`, ws.ID, user, ws.Revision, defaultRequest).Scan(&id); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, "DELETE FROM grants WHERE workspace_id=?", id); err != nil {
		return err
	}
	return tx.Commit()
}

type ArchiveAccess struct {
	Roster   string
	Team     bool
	External int
	Direct   int
}

// Bind the review to the actual set of recipients, including changes of role.
// Projections can outlive revoked invitations. Count the grants we will delete.
func (s *Store) ArchiveAudience(ctx context.Context, id, selected string) (ArchiveAccess, error) {
	var access ArchiveAccess
	err := s.db.QueryRowContext(ctx, `WITH members AS (
 SELECT m.user_id,m.role FROM memberships m JOIN workspaces w ON w.organization_id=m.organization_id WHERE w.id=?1)
 SELECT json_group_array(json_array(id,role,document,user_id) ORDER BY id),
 count(*) FILTER(WHERE document='member')>1,
 count(*) FILTER(WHERE document='' AND user_id NOT IN (SELECT user_id FROM members)),
 count(*) FILTER(WHERE document IN (SELECT value FROM json_each(?2)))
 FROM (SELECT id,role,document,user_id FROM grants WHERE workspace_id=?1
 UNION ALL SELECT user_id,role,'member',user_id FROM members)`, id, selected).
		Scan(&access.Roster, &access.Team, &access.External, &access.Direct)
	return access, err
}

// Restored entries inherit workspace access. Grants to other documents
// have no effect on who will see the restored content.
func (s *Store) RestoreAudience(ctx context.Context, id string) (ArchiveAccess, error) {
	var audience ArchiveAccess
	err := s.db.QueryRowContext(ctx, collaboratorRoster+`
 SELECT json_group_array(json_array(user_id,role,scope) ORDER BY user_id),
 count(*) FILTER(WHERE scope LIKE 'org:%')>1,
 count(*) FILTER(WHERE scope LIKE 'grant:%') FROM roster`, id, "").
		Scan(&audience.Roster, &audience.Team, &audience.External)
	return audience, err
}

// Stream only IDs. Former members, including former administrators, cannot
// enumerate an organization's retired workspaces.
func (s *Store) VisitRetiredWorkspaces(ctx context.Context, user string, emit func(string) error) error {
	rows, err := s.db.QueryContext(ctx, `SELECT p.id FROM purged_workspaces p
 JOIN workspaces w ON w.id=p.id JOIN memberships m ON m.organization_id=w.organization_id
 WHERE m.user_id=? AND m.role='admin' ORDER BY w.rowid`, user)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id string
		if err = rows.Scan(&id); err != nil {
			return err
		}
		if err = emit(id); err != nil {
			return err
		}
	}
	return rows.Err()
}

// Count grants that become usable on restoration. Membership supersedes
// direct invitations; a document grant also needs its live projection.
func (s *Store) ArchiveShareCount(ctx context.Context, source, views string) (int, error) {
	var count int
	err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM grants g
 JOIN workspaces w ON w.id=g.workspace_id
 WHERE g.workspace_id=?1 AND NOT EXISTS(
   SELECT 1 FROM memberships m WHERE m.organization_id=w.organization_id AND m.user_id=g.user_id)
 AND (g.document='' OR EXISTS(
   SELECT 1 FROM json_each(?2) WHERE value->>0=g.id AND value->>1=g.document))`, source, views).Scan(&count)
	return count, err
}
