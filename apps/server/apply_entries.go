package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"errors"

	"r6/server/internal/canonical"
)

func (op operation) saveEntries(ctx context.Context, tx *sql.Tx, assets map[string]bool) (map[string]bool, error) {
	textOnly, err := op.isPlainTextEdit(ctx, tx)
	if err != nil {
		return nil, err
	}
	for _, c := range op.Changes {
		if c.Asset != nil {
			assets[*c.Asset] = true
		}
		if err := c.saveEntry(ctx, tx, op.ID); err != nil {
			return nil, err
		}
	}
	if textOnly {
		// The validated tree and entry count are unchanged. A nil map rejects every file link.
		return nil, nil
	}
	// A link can refer to a page created later in the same batch.
	return checkEntries(ctx, tx)
}

func (op operation) isPlainTextEdit(ctx context.Context, tx *sql.Tx) (bool, error) {
	if len(op.Changes) != 1 || len(op.Assets) != 0 {
		return false, nil
	}
	c := op.Changes[0]
	if c.Base == nil || c.Kind != "document" || c.Asset != nil || len(c.Removed) != 0 || len(c.Rows) != 1 {
		return false, nil
	}
	r := c.Rows[0]
	rank, ok := r.orderKey()
	if !ok || !plainTextContent(r.Content) {
		return false, nil
	}
	var previous []byte
	err := tx.QueryRowContext(ctx, `SELECT r.content FROM entries e JOIN rows r ON r.document=e.id
		WHERE e.id=? AND e.version=? AND e.kind='document' AND e.asset IS NULL AND e.parent IS ? AND e.name=?
		AND r.id=? AND r.parent IS ? AND r.rank=?`,
		c.ID, *c.Base, c.Parent, canonical.NFC(c.Name), r.ID, r.Parent, rank).Scan(&previous)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return plainTextContent(previous), nil
}

func plainTextContent(raw []byte) bool {
	var content [1]part
	if json.Unmarshal(raw, &content, json.RejectUnknownMembers(true)) != nil {
		return false
	}
	p := content[0]
	return p.Text != nil && p == (part{Type: "text", Text: p.Text})
}
