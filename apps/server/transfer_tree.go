package main

import (
	"context"
	"database/sql"
	"encoding/json/v2"
	"path/filepath"
	"slices"
	"strconv"

	"r6/server/internal/canonical"
)

// Names and versions are all that is needed to bind a selection and its
// ancestors. Never include siblings or parent paths in the outgoing snapshot.
func transferEntries(ctx context.Context, db *sql.DB) (map[string]change, error) {
	rows, err := db.QueryContext(ctx, `SELECT id,kind,parent,CASE WHEN octet_length(name)<=? THEN name END,asset,version FROM entries LIMIT ?`, maxTreeNames, maxEntries+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	entries := make(map[string]change)
	remaining := maxTreeNames
	for rows.Next() {
		var entry change
		var name *string
		if err := rows.Scan(&entry.ID, &entry.Kind, &entry.Parent, &name, &entry.Asset, &entry.Base); err != nil {
			return nil, err
		}
		if name == nil || len(*name) > remaining || len(entries) >= maxEntries {
			return nil, errTooLarge
		}
		remaining -= len(*name)
		entry.Name = *name
		entries[entry.ID] = entry
	}
	return entries, rows.Err()
}

func (p *transferPlan) bindPath(space string, entries map[string]change, parent *string) error {
	for parent != nil {
		key := space + *parent
		if _, done := p.pathVersions[key]; done {
			return nil
		}
		entry, ok := entries[*parent]
		if !ok || entry.Kind != "folder" {
			return errConflict
		}
		p.pathVersions[key] = entry.Base
		parent = entry.Parent
	}
	return nil
}

func transferName(item change, used map[string]bool) string {
	name := canonical.NFC(item.Name)
	if !used[name] {
		return name
	}
	ext := ""
	if item.Kind == "file" {
		ext = filepath.Ext(name)
		if ext == name {
			ext = ""
		}
	}
	stem := name[:len(name)-len(ext)]
	// One more candidate than the number of reserved sibling names suffices.
	for i := 2; i <= len(used)+2; i++ {
		next := stem + " " + strconv.Itoa(i) + ext
		if !used[next] {
			return next
		}
	}
	return ""
}

func (p *transferPlan) build(ctx context.Context, s *server) error {
	var err error
	p.Entries, err = transferEntries(ctx, p.SourceDB)
	if err != nil {
		return err
	}
	if err := p.loadPrivate(ctx, s); err != nil {
		return err
	}
	destination, err := transferEntries(ctx, p.DestinationDB)
	if err != nil {
		return err
	}
	p.pathVersions = make(map[string]*string)
	if err := p.bindPath(p.Destination.ID, destination, p.Request.Parent); err != nil {
		return err
	}
	used := make(map[string]bool)
	for _, entry := range destination {
		if entry.Parent == nil && p.Request.Parent == nil || entry.Parent != nil && p.Request.Parent != nil && *entry.Parent == *p.Request.Parent {
			used[entry.Name] = true
		}
	}
	children := make(map[string][]string)
	for id, entry := range p.Entries {
		if entry.Parent != nil {
			children[*entry.Parent] = append(children[*entry.Parent], id)
		}
	}
	p.selected = slices.Clone(p.Request.Entries)
	remaining := maxTreeNames
	for i := 0; i < len(p.selected); i++ {
		id := p.selected[i]
		entry, found := p.Entries[id]
		// Reject overlapping selections, e.g. a folder and its own child.
		if !found || p.Result.IDs[id] != "" {
			return errConflict
		}
		if i >= maxEntries-len(destination) {
			return errTooLarge
		}
		name := entry.Name
		if i < len(p.Request.Entries) {
			if err := p.bindPath(p.Source.ID, p.Entries, entry.Parent); err != nil {
				return err
			}
			name = transferName(entry, used)
			used[name] = true
		}
		if len(name) > remaining {
			return errTooLarge
		}
		remaining -= len(name)
		p.Result.Names[id] = name
		p.Result.IDs[id] = p.newID("entry", id)
		slices.Sort(children[id])
		p.selected = append(p.selected, children[id]...)
	}
	if p.Request.Move {
		if err := p.checkDependencies(ctx); err != nil {
			return err
		}
	}
	return p.snapshots(ctx)
}

// Projected documents, discussion history and published copies have independent
// recipients. A destination must never silently acquire these relationships.
func (p *transferPlan) checkDependencies(ctx context.Context) error {
	ids, err := json.Marshal(p.selected)
	if err != nil {
		return err
	}
	for _, rule := range []struct {
		table, filter string
		block         transferBlock
	}{
		{"projections", "1", "transfer-shared"},
		{"comment_events", "1", "transfer-comments"},
		{"web_publications", "(author='' OR author=?2)", "transfer-published"},
	} {
		var exists bool
		err := p.SourceDB.QueryRowContext(ctx, "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name=?)", rule.table).Scan(&exists)
		if err != nil {
			return err
		}
		if !exists {
			continue
		}
		statement := "SELECT EXISTS(SELECT 1 FROM " + rule.table + " WHERE document IN (SELECT value FROM json_each(?1)) AND " + rule.filter + ")"
		args := []any{string(ids)}
		if rule.table == "web_publications" {
			args = append(args, p.User)
		}
		if err := p.SourceDB.QueryRowContext(ctx, statement, args...).Scan(&exists); err != nil {
			return err
		}
		if exists {
			return rule.block
		}
	}
	if len(p.selected) == len(p.Request.Private) {
		return nil
	}

	return checkExternalReferences(ctx, p.SourceDB, string(ids), p.Result.IDs)
}

func checkExternalReferences(ctx context.Context, db *sql.DB, ids string, selected map[string]string) error {
	// A surviving document must never point at a removed entry. Walk current
	// rows, not old event payloads that may refer to an earlier version.
	// Skip plain text without decoding it in Go. JSON keys can also be escaped.
	rows, err := db.QueryContext(ctx, `SELECT content FROM rows
        WHERE document NOT IN (SELECT value FROM json_each(?))
        AND (instr(content,'file_id') OR instr(content,'\u'))`, string(ids))
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var content []byte
		if err := rows.Scan(&content); err != nil {
			return err
		}
		refs := make(documentRefs)
		if err := refs.add(content); err != nil {
			return err
		}
		for id := range refs {
			if selected[id] != "" {
				return transferBlock("transfer-referenced")
			}
		}
	}
	return rows.Err()
}
