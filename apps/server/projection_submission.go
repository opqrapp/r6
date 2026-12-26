package main

import (
	"context"
	"database/sql"
	"errors"

	"golang.org/x/text/unicode/norm"

	"r6/server/internal/catalog"
)

type submission struct {
	workspace string
	body      string
}

// A guest writes one root document. The source operation carries the real
// parent, which is never sent to the guest. Its base is checked at commit.
func (op *operation) original(ctx context.Context, dir string, ws catalog.Workspace) ([]byte, error) {
	if *op.Seed || len(op.Changes) != 1 {
		return nil, errReadOnly
	}
	c := &op.Changes[0]
	if c.Kind != "document" || c.ID != ws.DocumentID || c.Parent != nil || c.Base == nil {
		return nil, errReadOnly
	}
	db, err := existingDB(ctx, dir)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	if err = db.QueryRowContext(ctx, "SELECT parent FROM entries WHERE id=? AND kind='document'", c.ID).Scan(&c.Parent); err != nil {
		return nil, err
	}
	op.Workspace = ws.SourceID
	return encodeOperation(*op)
}

func (g submission) receipt(ctx context.Context, tx *sql.Tx, source int64) (int64, error) {
	var seq int64
	err := tx.QueryRowContext(ctx, `SELECT seq FROM projected_events
        WHERE workspace=? AND source_seq=? AND seq>1 AND body=?`, g.workspace, source, g.body).Scan(&seq)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, errConflict
	}
	return seq, err
}

func (g submission) validate(ctx context.Context, tx *sql.Tx, op operation) error {
	c := op.Changes[0]
	var name string
	err := tx.QueryRowContext(ctx, `SELECT e.name FROM entries e JOIN projections p ON p.document=e.id
        WHERE p.id=? AND e.id=? AND e.version=? AND e.parent IS ?`, g.workspace, c.ID, c.Base, c.Parent).Scan(&name)
	if errors.Is(err, sql.ErrNoRows) {
		return errConflict
	}
	if err != nil {
		return err
	}
	if norm.NFC.String(c.Name) != name {
		return errReadOnly
	}
	// A stale edit may restore a link removed by another writer. Permit the
	// references seen since this invitation, never a guessed file or digest.
	refs, err := references(c.Rows)
	if err != nil {
		return errInvalid
	}
	for _, a := range op.Assets {
		refs[a.Hash] = true
	}
	if len(refs) == 0 {
		return nil
	}
	stmt, err := tx.PrepareContext(ctx, `SELECT 1 FROM projected_references
        WHERE workspace=? AND reference=?`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for ref := range refs {
		var one int
		err := stmt.QueryRowContext(ctx, g.workspace, ref).Scan(&one)
		if errors.Is(err, sql.ErrNoRows) {
			return errReadOnly
		}
		if err != nil {
			return err
		}
	}
	return nil
}
