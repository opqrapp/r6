package main

import (
	"context"
	"database/sql"
	"errors"
	"os"
	"path/filepath"

	"r6/server/internal/canonical"
)

// Bound validation of accumulated state as well as individual requests.
const (
	maxEntries = 100_000
	maxRows    = 250_000
)

func (op operation) apply(ctx context.Context, tx *sql.Tx, dir string, generated map[string]string) error {
	assets := make(map[string]bool)
	for _, a := range op.Assets {
		if text, ok := generated[a.Hash]; ok {
			if int64(len(text)) != *a.Size || contentHash([]byte(text)) != a.Hash {
				return errInvalid
			}
		} else if err := checkAssetFile(filepath.Join(dir, "assets", a.Hash), *a.Size); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, "INSERT INTO assets(hash,size,format) VALUES(?,?,?) ON CONFLICT(hash) DO NOTHING",
			a.Hash, *a.Size, a.Format); err != nil {
			return err
		}
		assets[a.Hash] = false
	}
	for _, c := range op.Changes {
		if c.Asset != nil {
			assets[*c.Asset] = true
		}
		if err := c.saveEntry(ctx, tx, op.ID); err != nil {
			return err
		}
	}
	// A link can refer to a page created later in the same batch.
	files, err := checkEntries(ctx, tx)
	if err != nil {
		return err
	}
	for _, c := range op.Changes {
		if c.Kind == "document" {
			if err := c.saveRows(ctx, tx, assets, files); err != nil {
				return err
			}
		}
	}
	for _, referenced := range assets {
		if !referenced {
			return errInvalid
		}
	}
	return nil
}

func checkAssetFile(path string, size int64) error {
	info, err := os.Lstat(path)
	if errors.Is(err, os.ErrNotExist) {
		return errMissing
	}
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() || info.Size() != size {
		return errMissing
	}
	return nil
}

func requireChange(result sql.Result, err error) error {
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n != 1 {
		return errConflict
	}
	return nil
}

func (c change) saveEntry(ctx context.Context, tx *sql.Tx, version string) error {
	// Swift compares canonically equivalent sibling names as equal.
	name := canonical.NFC(c.Name)
	if c.Base == nil {
		return requireChange(tx.ExecContext(ctx, `INSERT INTO entries(id,kind,parent,name,asset,version)
			VALUES(?,?,?,?,?,?) ON CONFLICT DO NOTHING`, c.ID, c.Kind, c.Parent, name, c.Asset, version))
	}
	return requireChange(tx.ExecContext(ctx, `UPDATE OR IGNORE entries SET parent=?,name=?,asset=?,version=?
		WHERE id=? AND kind=? AND version=?`, c.Parent, name, c.Asset, version, c.ID, c.Kind, *c.Base))
}

func checkEntries(ctx context.Context, tx *sql.Tx) (map[string]bool, error) {
	result, err := tx.QueryContext(ctx, "SELECT id,kind,coalesce(parent,'') FROM entries LIMIT ?", maxEntries+1)
	if err != nil {
		return nil, err
	}
	defer result.Close()
	parents := make(map[string]string)
	files := make(map[string]bool)
	folders := make(map[string]bool)
	for result.Next() {
		var id, kind, parent string
		if err := result.Scan(&id, &kind, &parent); err != nil {
			return nil, err
		}
		parents[id] = parent
		// The link part's file_id can identify a file or an outline document.
		files[id] = kind == "file" || kind == "document"
		folders[id] = kind == "folder"
	}
	if err := result.Err(); err != nil {
		return nil, err
	}
	if len(parents) > maxEntries {
		return nil, errTooLarge
	}
	for _, parent := range parents {
		if parent != "" && !folders[parent] {
			return nil, errConflict
		}
	}
	return files, checkTree(parents)
}

// Every parent chain must end at a root. Walking each edge once avoids recursion on deep outlines.
func checkTree(parents map[string]string) error {
	const (
		visiting = 1
		complete = 2
	)
	state := make(map[string]uint8, len(parents))
	for start := range parents {
		id := start
		for id != "" && state[id] != complete {
			parent, exists := parents[id]
			if !exists || state[id] == visiting {
				return errConflict
			}
			state[id] = visiting
			id = parent
		}
		for id = start; id != "" && state[id] == visiting; id = parents[id] {
			state[id] = complete
		}
	}
	return nil
}

func (c change) saveRows(ctx context.Context, tx *sql.Tx, assets, files map[string]bool) error {
	// Existing receivers still bound individual changes. Larger documents
	// are accumulated across ordinary, versioned batches.
	if len(c.Rows) > maxRows || len(c.Removed) > maxRows {
		return errTooLarge
	}
	// Random UUID inserts touch thousands of index pages in one upload.
	// Keep the hot pages until commit. This connection closes after the write.
	if len(c.Rows) >= 1024 {
		if _, err := tx.ExecContext(ctx, "PRAGMA cache_size=-16384"); err != nil {
			return err
		}
	}
	// A move removes the source before the destination can take the same IDs.
	seen := make(map[string]bool)
	for _, id := range c.Removed {
		if !uuid.MatchString(id) || seen[id] {
			return errInvalid
		}
		seen[id] = true
		if err := requireChange(tx.ExecContext(ctx, "DELETE FROM rows WHERE id=? AND document=?", id, c.ID)); err != nil {
			return err
		}
	}
	stmt, err := tx.PrepareContext(ctx, `INSERT INTO rows(id,document,parent,rank,content,crdt) VALUES(?,?,?,?,?,nullif(?,''))
		ON CONFLICT(id) DO UPDATE SET parent=excluded.parent,rank=excluded.rank,content=excluded.content,crdt=excluded.crdt
		WHERE rows.document=excluded.document`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	positions := make([]siblingPosition, 0, len(c.Rows))
	legacy := len(c.Rows) > 0 && c.Rows[0].Position != nil
	for _, r := range c.Rows {
		rank, ok := r.orderKey()
		if !ok || legacy != (r.Position != nil) || seen[r.ID] || !r.valid(assets, files) {
			return errInvalid
		}
		if !legacy {
			positions = append(positions, siblingPosition{Parent: r.Parent, Rank: rank})
		}
		seen[r.ID] = true
		if err := requireChange(stmt.ExecContext(ctx, r.ID, c.ID, r.Parent, rank, string(r.Content), string(r.CRDT))); err != nil {
			return err
		}
	}
	return c.checkRows(ctx, tx, legacy, positions)
}

func (c change) checkRows(ctx context.Context, tx *sql.Tx, legacy bool, positions []siblingPosition) error {
	var wasRanked bool
	if err := tx.QueryRowContext(ctx, "SELECT ranked FROM entries WHERE id=?", c.ID).Scan(&wasRanked); err != nil {
		return err
	}
	if wasRanked && legacy {
		return errConflict
	}
	if wasRanked || (!legacy && len(c.Rows) > 0) {
		if err := c.checkRankedRows(ctx, tx, positions); err != nil {
			return err
		}
		if !wasRanked {
			return requireChange(tx.ExecContext(ctx, "UPDATE entries SET ranked=1 WHERE id=?", c.ID))
		}
		return nil
	}
	ranked := false
	rows, err := tx.QueryContext(ctx, `SELECT id,coalesce(parent,''),rank FROM rows
		WHERE document=? ORDER BY parent,rank LIMIT ?`, c.ID, maxRows+1)
	if err != nil {
		return err
	}
	defer rows.Close()
	parents := make(map[string]string)
	previous, last, next := "", "", int64(0)
	for rows.Next() {
		var id, parent, rank string
		if err := rows.Scan(&id, &parent, &rank); err != nil {
			return err
		}
		if previous != parent {
			previous, last, next = parent, "", 0
		}
		if last == rank {
			return errConflict
		}
		if !ranked && rank != legacyRank(next) {
			if legacy {
				return errConflict
			}
			// A deletion with no shifted siblings is the first sparse edit.
			ranked = true
		}
		last = rank
		next++ // SQL limits this pass to maxRows+1.
		parents[id] = parent
	}
	if err := rows.Err(); err != nil {
		return err
	}
	if len(parents) == 0 {
		return errConflict
	}
	if len(parents) > maxRows {
		return errTooLarge
	}
	if err := checkTree(parents); err != nil {
		return err
	}
	if ranked {
		return requireChange(tx.ExecContext(ctx, "UPDATE entries SET ranked=1 WHERE id=?", c.ID))
	}
	return nil
}
