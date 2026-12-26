package catalog

import (
	"context"
	"database/sql"
	"math"
)

// UpdateWorkspace checks current membership and revision in the same write
// transaction. The server resolves publication and default status while locked.
func (s *Store) UpdateWorkspace(ctx context.Context, user, id string, revision int64, name string, deleted *bool,
	localOnly bool, published func(string) (bool, error)) (Workspace, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Workspace{}, err
	}
	defer tx.Rollback()
	ws, err := scanWorkspace(tx.QueryRowContext(ctx, accessible+" AND a.id=? AND a.role='owner'", user, id))
	if err != nil {
		return Workspace{}, err
	}
	ws.Published, err = published(ws.ID)
	if err != nil {
		return Workspace{}, err
	}
	if !ws.Published && (!localOnly || ws.RegisteredBy != user) {
		return Workspace{}, sql.ErrNoRows
	}
	primary, _, err := defaultInOrganization(ctx, tx, ws.OrganizationID, localOnly, published)
	if err != nil {
		return Workspace{}, err
	}
	ws.IsDefault = ws.ID == primary
	if ws.Deleted && deleted == nil {
		return Workspace{}, sql.ErrNoRows
	}
	same := (deleted != nil && ws.Deleted == *deleted) || (deleted == nil && name == ws.Name)
	if revision != ws.Revision {
		// A lost response may be retried once with the immediately preceding revision.
		if same && revision >= 0 && revision == ws.Revision-1 {
			return ws, nil
		}
		return Workspace{}, ErrConflict
	}
	if same {
		return ws, nil
	}
	if ws.Revision == math.MaxInt64 || (deleted != nil && *deleted && ws.IsDefault) {
		return Workspace{}, ErrConflict
	}
	if deleted != nil {
		ws.Deleted = *deleted
	} else {
		ws.Name = name
	}
	ws.Revision++
	_, err = tx.ExecContext(ctx, `INSERT INTO workspace_metadata(workspace_id,display_name,deleted,revision)
        VALUES(?,?,?,?) ON CONFLICT(workspace_id) DO UPDATE SET
        display_name=excluded.display_name,deleted=excluded.deleted,revision=excluded.revision`,
		ws.ID, ws.Name, ws.Deleted, ws.Revision)
	if err != nil {
		return Workspace{}, err
	}
	return ws, tx.Commit()
}
