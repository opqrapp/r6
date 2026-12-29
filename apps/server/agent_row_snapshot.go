package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"maps"
	"slices"
	"strconv"
	"strings"

	"r6/server/internal/agents"
	"r6/server/internal/comments"
)

type plannedRow struct {
	row
	created, changed bool
}

func (r *plannedRow) parentID() string {
	if r.Parent == nil {
		return ""
	}
	return *r.Parent
}

// Siblings are ordered by rank. Each live row occurs once under its current
// parent. Work only on the snapshot until the requester accepts the preview.
type agentOutline struct {
	nodes    map[string]*plannedRow
	children map[string][]*plannedRow
	targets  map[string]comments.Segment
	changed  []*plannedRow
	removed  []string
}

// A whole document may exceed a single sync event. Load the parent/order
// index to check moves and count deleted descendants, but fetch bodies and
// CRDT runs only for the current request's directly referenced rows.
func readAgentOutline(ctx context.Context, tx *sql.Tx, document string, targets map[string]comments.Segment,
	edits []agents.Edit) (*agentOutline, error) {
	wanted := make(map[string]bool)
	for _, e := range edits {
		for _, ref := range []string{e.Target, e.RelativeTo} {
			if s, ok := targets[ref]; ok {
				wanted[s.RowID] = true
			}
		}
	}
	ids, err := json.Marshal(wanted)
	if err != nil {
		return nil, err
	}
	rows, err := tx.QueryContext(ctx, `WITH wanted AS (SELECT key FROM json_each(?))
		SELECT id,parent,json_quote(rank),CASE WHEN id IN wanted THEN content END,
			CASE WHEN id IN wanted THEN crdt END FROM rows
		WHERE document=? ORDER BY parent,rank LIMIT ?`, string(ids), document, maxRows+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	o := &agentOutline{
		nodes:    make(map[string]*plannedRow),
		children: make(map[string][]*plannedRow),
		targets:  maps.Clone(targets),
	}
	remaining := maxPayload
	for rows.Next() {
		var node plannedRow
		var rank, content, crdt []byte
		if err := rows.Scan(&node.ID, &node.Parent, &rank, &content, &crdt); err != nil {
			return nil, err
		}
		size := len(rank) + len(content) + len(crdt)
		if len(o.nodes) >= maxRows || size > remaining {
			return nil, errTooLarge
		}
		remaining -= size
		node.Rank, node.Content, node.CRDT = rank, content, crdt
		o.nodes[node.ID] = &node
		parent := node.parentID()
		o.children[parent] = append(o.children[parent], &node)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(o.nodes) == 0 {
		return nil, errConflict
	}
	return o, nil
}

func (o *agentOutline) resolve(ref string) (*plannedRow, agentRowText, error) {
	segment, ok := o.targets[ref]
	if !ok || ref == "" {
		return nil, agentRowText{}, errInvalid
	}
	node := o.nodes[segment.RowID]
	if node == nil {
		return nil, agentRowText{}, errConflict
	}
	body, err := readAgentRow(node.row, segment.Quote != "")
	if err == nil && body.quoted && !node.changed {
		// Also check the selection when used as a move or insertion anchor.
		_, _, err = body.bounds(segment)
	}
	return node, body, err
}

// Number the current path so identical titles are distinguishable in a batch.
func (o *agentOutline) path(node *plannedRow) (string, error) {
	var steps []string
	var digits int
	for {
		if node == nil || len(steps) >= len(o.nodes) {
			return "", errConflict
		}
		parent := node.parentID()
		index := slices.Index(o.children[parent], node)
		if index < 0 {
			return "", errConflict
		}
		step := strconv.Itoa(index + 1)
		digits += len(step)
		// Each previous step adds one separator. Never hide a distinguishing ancestor.
		if digits+len(steps) > comments.MaxPreview {
			return "", errTooLarge
		}
		steps = append(steps, step)
		if parent == "" {
			break
		}
		node = o.nodes[parent]
	}
	slices.Reverse(steps)
	return strings.Join(steps, "."), nil
}
