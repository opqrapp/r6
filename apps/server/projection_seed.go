package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"path/filepath"
	"sort"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

// The sharing lock excludes source edits until the catalog publishes the new
// alias. A fresh alias always starts at the document's current version.
func (s *server) createProjection(ctx context.Context, ws catalog.Workspace, document, alias string) error {
	db, err := existingDB(ctx, filepath.Join(s.root, ws.SourceID))
	if err != nil {
		return err
	}
	defer db.Close()
	var c change
	var source int64
	seed := true
	op := operation{Workspace: alias, Seed: &seed, Assets: []asset{}}
	c.ID, c.Kind, c.Removed = document, "document", []string{}
	err = db.QueryRowContext(ctx, `SELECT e.name,e.version,v.seq FROM entries e JOIN events v ON v.operation=e.version
        WHERE e.id=? AND e.kind='document'`, document).Scan(&c.Name, &op.ID, &source)
	if err != nil {
		return err
	}
	c.Rows, err = snapshotRows(ctx, db, document)
	if err != nil {
		return err
	}
	op.Changes = []change{c}
	refs, err := references(c.Rows)
	if err != nil {
		return err
	}
	for id := range refs {
		if !hash.MatchString(id) {
			continue
		}
		a := asset{Hash: id}
		if err := db.QueryRowContext(ctx, "SELECT size,format FROM assets WHERE hash=?", id).Scan(&a.Size, &a.Format); err != nil {
			return err
		}
		op.Assets = append(op.Assets, a)
	}
	sort.Slice(op.Assets, func(i, j int) bool { return op.Assets[i].Hash < op.Assets[j].Hash })
	body, err := encodeOperation(op)
	if err != nil {
		return err
	}
	size := int64(len(body))
	release, err := s.reserveBytes(ctx, ws.OrganizationID, size)
	if err != nil {
		return err
	}
	var committed int64
	defer func() { release(committed) }()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.ExecContext(ctx, "INSERT INTO projections(id,document) VALUES(?,?)", alias, document); err != nil {
		return err
	}
	payload := string(body)
	if err = recordProjection(ctx, tx, alias, 1, source, &payload, refs); err != nil {
		return err
	}
	if err = comments.Snapshot(ctx, tx, alias, document); err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	committed = size
	return nil
}

func snapshotRows(ctx context.Context, db *sql.DB, document string) ([]row, error) {
	rows, err := db.QueryContext(ctx, `SELECT id,parent,rank,content,coalesce(crdt,'') FROM rows
        WHERE document=? ORDER BY parent,rank LIMIT ?`, document, maxRows+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var result []row
	remaining := maxPayload
	for rows.Next() {
		var r row
		var rank, content, crdt string
		if err := rows.Scan(&r.ID, &r.Parent, &rank, &content, &crdt); err != nil {
			return nil, err
		}
		// A single stored row came from a bounded request. Bound their aggregate
		// before constructing the one seed event the desktop protocol expects.
		size := len(r.ID) + len(rank) + len(content) + len(crdt)
		if len(result) >= maxRows || size > remaining {
			return nil, errTooLarge
		}
		remaining -= size
		r.Rank, err = json.Marshal(rank)
		if err != nil {
			return nil, err
		}
		r.Content = []byte(content)
		if crdt != "" {
			r.CRDT = []byte(crdt)
		}
		result = append(result, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(result) == 0 {
		return nil, errors.New("empty document snapshot")
	}
	return result, nil
}

// No catalog row points to these projections. Reclaim the snapshot and exact
// guest receipts without modifying the owner's source history or any asset.
func (s *server) dropProjections(ctx context.Context, ws catalog.Workspace, aliases []string) error {
	if len(aliases) == 0 {
		return nil
	}
	db, err := existingDB(ctx, filepath.Join(s.root, ws.SourceID))
	if err != nil {
		return err
	}
	defer db.Close()
	s.quota.mu.Lock()
	defer s.quota.mu.Unlock()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var freed int64
	for _, alias := range aliases {
		var size int64
		err := tx.QueryRowContext(ctx, `SELECT coalesce(sum(octet_length(body)),0)
            FROM projected_events WHERE workspace=?`, alias).Scan(&size)
		if err != nil {
			return err
		}
		if size < 0 || size > maxOrganizationBytes-freed {
			return errStorage
		}
		freed += size
		if _, err = tx.ExecContext(ctx, "DELETE FROM projections WHERE id=?", alias); err != nil {
			return err
		}
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	if usage := s.quota.usage[ws.OrganizationID]; usage != nil {
		if freed > usage.used {
			return errStorage
		}
		usage.used -= freed
	}
	return nil
}
