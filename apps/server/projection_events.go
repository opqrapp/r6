package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"
	"math"

	"r6/server/internal/catalog"
)

// A projection indexes the source log in the same transaction as each write.
// An event touching several documents has exactly one entry in each matching
// stream. Its other changes and unrelated assets must never cross the boundary.
func indexProjections(ctx context.Context, tx *sql.Tx, op operation, seq int64, guest *submission) error {
	rows, err := tx.QueryContext(ctx, `SELECT p.id,p.document,
        (SELECT max(seq) FROM projected_events e WHERE e.workspace=p.id)
        FROM projections p LIMIT ?`, catalog.MaxGrants+1)
	if err != nil {
		return err
	}
	defer rows.Close()
	type cursor struct {
		id   string
		last int64
	}
	cursors := make(map[string][]cursor)
	count := 0
	for rows.Next() {
		var doc string
		var c cursor
		if err := rows.Scan(&c.id, &doc, &c.last); err != nil {
			return err
		}
		if count >= catalog.MaxGrants || c.last == math.MaxInt64 {
			return catalog.ErrLimit
		}
		count++
		cursors[doc] = append(cursors[doc], c)
	}
	if err := rows.Err(); err != nil || len(cursors) == 0 {
		return err
	}
	for _, c := range op.Changes {
		if len(cursors[c.ID]) == 0 {
			continue
		}
		refs, err := references(c.Rows)
		if err != nil {
			return err
		}
		for _, projection := range cursors[c.ID] {
			var body *string
			if guest != nil && guest.workspace == projection.id {
				body = &guest.body
			}
			if err := recordProjection(ctx, tx, projection.id, projection.last+1, seq, body, refs); err != nil {
				return err
			}
		}
	}
	return nil
}

func recordProjection(ctx context.Context, tx *sql.Tx, id string, seq, source int64, body *string, refs documentRefs) error {
	_, err := tx.ExecContext(ctx, "INSERT INTO projected_events(workspace,seq,source_seq,body) VALUES(?,?,?,?)",
		id, seq, source, body)
	if err != nil || len(refs) == 0 {
		return err
	}
	stmt, err := tx.PrepareContext(ctx, "INSERT OR IGNORE INTO projected_references(workspace,reference) VALUES(?,?)")
	if err != nil {
		return err
	}
	defer stmt.Close()
	for ref := range refs {
		if _, err := stmt.ExecContext(ctx, id, ref); err != nil {
			return err
		}
	}
	return nil
}

type rowQueryer interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}

func latestProjection(ctx context.Context, db rowQueryer, id string) (int64, error) {
	var last int64
	err := db.QueryRowContext(ctx, "SELECT coalesce(max(seq),0) FROM projected_events WHERE workspace=?", id).Scan(&last)
	if err == nil && last == 0 {
		err = sql.ErrNoRows
	}
	return last, err
}

func readProjectedPage(ctx context.Context, dir string, ws catalog.Workspace, after int64) (page, error) {
	var batch page
	db, err := existingDB(ctx, dir)
	if err != nil {
		return batch, err
	}
	defer db.Close()
	last, err := latestProjection(ctx, db, ws.ID)
	if err != nil {
		return batch, err
	}
	if after > last {
		return batch, errConflict
	}
	rows, err := db.QueryContext(ctx, `SELECT p.seq,p.body IS NOT NULL,coalesce(p.body,e.payload)
        FROM projected_events p JOIN events e ON e.seq=p.source_seq
        WHERE p.workspace=? AND p.seq>? AND p.seq<=? ORDER BY p.seq LIMIT 64`, ws.ID, after, last)
	if err != nil {
		return batch, err
	}
	defer rows.Close()
	const pageBytes = 2 << 20
	total := 0
	for rows.Next() {
		var seq int64
		var exact bool
		var raw []byte
		if err := rows.Scan(&seq, &exact, &raw); err != nil {
			return batch, err
		}
		if len(raw) > maxPayload || seq-after != 1 {
			return batch, errors.New("invalid document event log")
		}
		// A small projected change can share its source event with a very
		// large private document. Also bound the bytes decoded on the server.
		size := len(raw)
		if total > 0 && size > pageBytes-total {
			break
		}
		if !exact {
			raw, err = project(raw, ws)
			if err != nil {
				return batch, err
			}
		}
		if total > 0 && len(raw) > pageBytes-total {
			break
		}
		e := eventFor(raw)
		e.Seq = seq
		batch.Events = append(batch.Events, e)
		total += max(size, len(raw))
		after = seq
		if total >= pageBytes {
			break
		}
	}
	batch.HasMore = after < last
	return batch, rows.Err()
}

func project(raw []byte, ws catalog.Workspace) ([]byte, error) {
	op, err := parse(raw, ws.SourceID)
	if err != nil {
		return nil, err
	}
	for _, c := range op.Changes {
		if c.ID != ws.DocumentID || c.Kind != "document" {
			continue
		}
		refs, err := references(c.Rows)
		if err != nil {
			return nil, err
		}
		c.Parent = nil
		op.Workspace = ws.ID
		op.Changes = []change{c}
		filtered := make([]asset, 0, len(refs))
		for _, a := range op.Assets {
			if refs[a.Hash] {
				filtered = append(filtered, a)
			}
		}
		op.Assets = filtered
		return encodeOperation(op)
	}
	return nil, errors.New("missing document in projected event")
}

func encodeOperation(op operation) ([]byte, error) {
	// Omitting absent parents keeps compact, near-limit row batches readable
	// after projection. Adding a null parent for every root row can exceed 64 MiB.
	result, err := json.Marshal(op, json.OmitZeroStructFields(true))
	if len(result) > maxPayload {
		return nil, errTooLarge
	}
	return result, err
}

// A file link is a UUID. Inline attachments use a SHA-256 digest. The
// protocol validators enforce these distinct namespaces before storage.
type documentRefs map[string]bool

func references(rows []row) (documentRefs, error) {
	refs := make(documentRefs)
	for _, r := range rows {
		if err := refs.add(r.Content); err != nil {
			return refs, err
		}
	}
	return refs, nil
}

func (refs documentRefs) add(content []byte) error {
	var parts []struct {
		Asset string `json:"asset_id"`
		File  string `json:"file_id"`
	}
	if err := json.Unmarshal(content, &parts); err != nil {
		return err
	}
	for _, p := range parts {
		if p.Asset != "" {
			refs[p.Asset] = true
		}
		if p.File != "" {
			refs[p.File] = true
		}
	}
	return nil
}
