package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
)

// A ranked document grows over many ordinary, independently retriable events.
// Keep the smaller maxRows limit for legacy dense lists and snapshot consumers.
const maxRankedRows = 2_000_000

// Install lazily under the writer's transaction. Existing v2 databases count each
// document just once, after the first edit. The triggers keep this cache correct
// across rollbacks, older writers and whole-document transfers.
const rowCountSchema = `
CREATE TABLE IF NOT EXISTS document_row_counts (
    document TEXT PRIMARY KEY, n INTEGER NOT NULL CHECK(n >= 0)
) STRICT;
CREATE TRIGGER IF NOT EXISTS count_row_insert AFTER INSERT ON rows BEGIN
    UPDATE document_row_counts SET n=n+1 WHERE document=new.document;
END;
CREATE TRIGGER IF NOT EXISTS count_row_delete AFTER DELETE ON rows BEGIN
    UPDATE document_row_counts SET n=n-1 WHERE document=old.document;
END;`

func checkRankedSize(ctx context.Context, tx *sql.Tx, doc string) error {
	if _, err := tx.ExecContext(ctx, rowCountSchema); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO document_row_counts
		SELECT ?1, (SELECT count(*) FROM rows WHERE document=?1)
		WHERE NOT EXISTS (SELECT 1 FROM document_row_counts WHERE document=?1)`, doc); err != nil {
		return err
	}
	var size int
	if err := tx.QueryRowContext(ctx, "SELECT n FROM document_row_counts WHERE document=?", doc).Scan(&size); err != nil {
		return err
	}
	if size == 0 {
		return errConflict
	}
	if size > maxRankedRows {
		return errTooLarge
	}
	return nil
}

type siblingPosition struct {
	Parent *string `json:"p"`
	Rank   string  `json:"r"`
}

// Previously committed edges are valid. A new conflict must involve a new rank,
// a child left behind by a deletion, or an ancestor chain of a changed row.
// Check the final state so rank swaps and moving a child before deleting its
// parent are both legal. CROSS JOIN keeps the bounded ID list as the outer loop.
func (c change) checkRankedRows(ctx context.Context, tx *sql.Tx, positions []siblingPosition) error {
	if err := checkRankedSize(ctx, tx, c.ID); err != nil {
		return err
	}
	if len(c.Removed) > 0 {
		if err := checkAffected(ctx, tx, c.ID, c.Removed, `SELECT EXISTS(
			SELECT 1 FROM json_each(?1) ids CROSS JOIN rows r
			WHERE r.document=?2 AND r.parent=ids.value)`); err != nil {
			return err
		}
	}
	if len(c.Rows) == 0 {
		return nil
	}
	// Check the covering row_order index directly. A second sibling with
	// this key is a conflict, regardless of the row IDs or operation order.
	if err := checkAffected(ctx, tx, c.ID, positions, `SELECT EXISTS(
		SELECT 1 FROM json_each(?1) keys WHERE EXISTS(
			SELECT 1 FROM rows WHERE document=?2
			AND parent IS json_extract(keys.value,'$.p') AND rank=json_extract(keys.value,'$.r')
			LIMIT 1 OFFSET 1))`); err != nil {
		return err
	}
	var children []string
	for _, row := range c.Rows {
		if row.Parent != nil {
			children = append(children, row.ID)
		}
	}
	if len(children) == 0 {
		return nil
	}
	// UNION visits even cyclic/shared ancestors just once. A node is valid
	// precisely when reachable from a root in this induced forest. A missing
	// or foreign parent, like a cycle, leaves nodes unreachable.
	return checkAffected(ctx, tx, c.ID, children, `WITH RECURSIVE
		ancestors(id,parent) AS MATERIALIZED (
			SELECT r.id,r.parent FROM json_each(?1) ids CROSS JOIN rows r WHERE r.id=ids.value
			UNION
			SELECT r.id,r.parent FROM ancestors a CROSS JOIN rows r WHERE r.id=a.parent AND r.document=?2
		), reachable(id) AS (
			SELECT id FROM ancestors WHERE parent IS NULL
			UNION ALL
			SELECT a.id FROM reachable r JOIN ancestors a ON a.parent=r.id
		)
		SELECT (SELECT count(*) FROM ancestors)<>(SELECT count(*) FROM reachable)`)
}

func checkAffected[T any](ctx context.Context, tx *sql.Tx, doc string, keys []T, query string) error {
	raw, err := json.Marshal(keys)
	if err != nil {
		return err
	}
	var conflict bool
	if err := tx.QueryRowContext(ctx, query, string(raw), doc).Scan(&conflict); err != nil {
		return err
	}
	if conflict {
		return errConflict
	}
	return nil
}
