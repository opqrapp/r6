package main

import (
	"context"
	"database/sql"
	"net/http"
	"path/filepath"
)

// UUIDs and kinds are bounded by the sync protocol. Bound the remaining
// variable-length field before constructing a single cross-document snapshot.
const maxTreeNames = 8 << 20

type treeEntry struct {
	ID     string  `json:"id"`
	Kind   string  `json:"kind"`
	Parent *string `json:"parent"`
	Name   string  `json:"name"`
}

type treeSnapshot struct {
	Workspace string      `json:"workspace"`
	Entries   []treeEntry `json:"entries"`
}

func (s *server) entries(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !ws.Published {
		fault(w, sql.ErrNoRows)
		return
	}
	list, err := readTree(r.Context(), filepath.Join(s.root, ws.SourceID), ws.DocumentID)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if !s.recheck(w, r) {
		return
	}
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	writeJSON(w, http.StatusOK, treeSnapshot{Workspace: ws.ID, Entries: list})
}

func readTree(ctx context.Context, dir, document string) ([]treeEntry, error) {
	db, err := existingDB(ctx, dir)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	rows, err := db.QueryContext(ctx, `SELECT id,kind,CASE WHEN ?1='' THEN parent END,
        CASE WHEN octet_length(name)<=?2 THEN name END FROM entries
        WHERE ?1='' OR id=?1 ORDER BY rowid LIMIT ?3`, document, maxTreeNames, maxEntries+1)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []treeEntry
	remaining := maxTreeNames
	for rows.Next() {
		var entry treeEntry
		var name *string
		if err := rows.Scan(&entry.ID, &entry.Kind, &entry.Parent, &name); err != nil {
			return nil, err
		}
		if name == nil || len(*name) > remaining || len(list) >= maxEntries {
			return nil, errTooLarge
		}
		entry.Name = *name
		remaining -= len(entry.Name)
		list = append(list, entry)
	}
	return list, rows.Err()
}
