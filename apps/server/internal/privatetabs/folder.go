package privatetabs

import (
	"context"
	"database/sql"
	"errors"
	"math"
)

// Folder is private to one author, independent of tab count and the shared file tree.
// A client sends its last observed revision. A stale change receives the winner.
type Folder struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Parent   string `json:"parent,omitzero"`
	Deleted  bool   `json:"deleted"`
	Revision int64  `json:"revision"`
}

func (scope Scope) folder(ctx context.Context, tx *sql.Tx, update *Folder) (*Folder, error) {
	if update != nil {
		if update.Revision < 0 || update.Revision == math.MaxInt64 {
			return nil, ErrConflict
		}
		if _, err := tx.ExecContext(ctx, `CREATE TABLE IF NOT EXISTS private_draft_folders (
			workspace TEXT NOT NULL, author TEXT NOT NULL, id TEXT NOT NULL, name TEXT NOT NULL,
			parent TEXT NOT NULL, deleted INTEGER NOT NULL CHECK(deleted IN (0,1)),
			revision INTEGER NOT NULL CHECK(revision > 0), PRIMARY KEY(workspace,author)
		) STRICT`); err != nil {
			return nil, err
		}
	} else {
		var ready bool
		err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table'
			AND name='private_draft_folders')`).Scan(&ready)
		if err != nil || !ready {
			return nil, err
		}
	}
	var current Folder
	err := tx.QueryRowContext(ctx, `SELECT id,name,parent,deleted,revision FROM private_draft_folders
		WHERE workspace=? AND author=?`, scope.Workspace, scope.Author).
		Scan(&current.ID, &current.Name, &current.Parent, &current.Deleted, &current.Revision)
	if errors.Is(err, sql.ErrNoRows) {
		if update == nil || update.Revision != 0 {
			return nil, nil
		}
	} else if err != nil {
		return nil, err
	}
	if update == nil || current.Revision != update.Revision {
		return &current, nil
	}
	next := *update
	next.Revision++
	_, err = tx.ExecContext(ctx, `INSERT OR REPLACE INTO private_draft_folders
		(workspace,author,id,name,parent,deleted,revision) VALUES(?,?,?,?,?,?,?)`,
		scope.Workspace, scope.Author, next.ID, next.Name, next.Parent, next.Deleted, next.Revision)
	return &next, err
}
