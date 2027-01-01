package main

import (
	"context"
	"database/sql"
	"errors"
	"net/http"
	"sync"
)

type archiveAction string

const (
	archiveList    archiveAction = "list"
	archivePrivate archiveAction = "private"
	archiveRetired archiveAction = "retired"
	archivePreview archiveAction = "preview"
	archiveMove    archiveAction = "archive"
	archiveRestore archiveAction = "restore"
	archivePurge   archiveAction = "purge"
)

type archiveRequest struct {
	Action    archiveAction `json:"action"`
	After     string        `json:"after,omitzero"`
	Workspace string        `json:"workspace"`
	ID        string        `json:"id"`
	Token     string        `json:"token"`
	Name      string        `json:"name"`
	Parent    string        `json:"parent"`
}
type archiveItem struct {
	Workspace    string `json:"workspace"`
	ID           string `json:"id"`
	Kind         string `json:"kind"`
	Name         string `json:"name"`
	Org          string `json:"org"`
	Token        string `json:"token"`
	Count        int    `json:"count"`
	RestoreCount int    `json:"restoreCount"`
	Nested       int    `json:"nested"`
	Shared       int    `json:"shared"`
	Path         string `json:"path,omitzero"`
	Direct       int    `json:"direct,omitzero"`
	Published    int    `json:"published,omitzero"`
	External     int    `json:"external,omitzero"`
	Team         bool   `json:"team,omitzero"`
	ImpactKnown  bool   `json:"impactKnown,omitzero"`
	Detail       string `json:"detail"`
	Parent       string `json:"parent"`
}
type archiveResponse struct {
	Items []archiveItem `json:"items"`
	Next  string        `json:"next,omitzero"`
}
type archiveConflict string

func (e archiveConflict) Error() string { return string(e) }

func (in archiveRequest) listing() bool {
	return in.Action == archiveList || in.Action == archiveRetired || in.Action == archivePrivate
}

func (in archiveRequest) valid() bool {
	if in.Action != archiveRestore && (in.Name != "" || in.Parent != "") {
		return false
	}
	if in.listing() {
		return in.ID == "" && in.Workspace == "" && in.Token == ""
	}
	if in.After != "" || !uuid.MatchString(in.Workspace) || (in.ID != "" && !uuid.MatchString(in.ID)) {
		return false
	}
	switch in.Action {
	case archivePreview:
		return in.Token == ""
	case archiveMove, archiveRestore:
		return in.ID != "" && hash.MatchString(in.Token)
	case archivePurge:
		return hash.MatchString(in.Token)
	}
	return false
}

func (s *server) archive(w http.ResponseWriter, r *http.Request) {
	var in archiveRequest
	if !readRequest(w, r, &in) {
		return
	}
	if !in.valid() || r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	var gate sync.Locker = &s.workspaceWrites
	if in.listing() || in.Action == archivePreview {
		gate = s.workspaceWrites.RLocker()
	}
	gate.Lock()
	if s.session(w, r) != current(r) {
		gate.Unlock()
		return
	}
	var result archiveResponse
	var err error
	if in.listing() {
		result, err = s.archivePage(r.Context(), current(r), in)
	} else {
		result.Items, err = s.runArchive(r.Context(), current(r), in)
	}
	gate.Unlock()
	if blocked, ok := errors.AsType[archiveConflict](err); ok {
		fail(w, 409, blocked.Error())
		return
	}
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, 200, result)
}

func (s *server) runArchive(ctx context.Context, user string, in archiveRequest) ([]archiveItem, error) {
	ws, err := s.catalog.ArchiveWorkspace(ctx, user, in.Workspace)
	if err != nil {
		return nil, err
	}
	if !ws.CanManage && !(ws.Inherited && ws.Role == "editor" && in.ID != "" && (in.Action == archivePreview || in.Action == archiveMove)) {
		return nil, errReadOnly
	}
	if ws.Deleted != (in.ID == "" && in.Action == archivePurge) {
		return nil, errConflict
	}
	db, err := s.archiveDB(ctx, user, ws)
	if err != nil {
		return nil, err
	}
	if db != nil {
		defer db.Close()
	}
	if in.ID == "" {
		item, err := s.spaceArchiveItem(ctx, db, user, ws)
		if err != nil {
			return nil, err
		}
		if in.Action == archivePreview {
			return []archiveItem{item}, nil
		}
		if in.Token != item.Token {
			return nil, errConflict
		}
		if db != nil {
			if err = s.checkArchivePrivate(ctx, db, ws.ID); err != nil {
				return nil, err
			}
		}
		return nil, s.purgeWorkspace(ctx, user, ws)
	}
	if db == nil {
		return nil, sql.ErrNoRows
	}
	if in.Action == archiveRestore || in.Action == archivePurge {
		return nil, s.consumeArchive(ctx, db, user, ws, in)
	}
	plan, err := s.planArchive(ctx, db, user, ws, in.ID)
	if err != nil {
		return nil, err
	}
	if in.Action == archivePreview {
		return []archiveItem{plan.item}, nil
	}
	if in.Token != plan.item.Token {
		return nil, errConflict
	}
	return nil, s.storeArchive(ctx, db, ws, plan)
}
