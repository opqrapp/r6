package main

import (
	"encoding/json/v2"
	"errors"
	"net/http"
	"path/filepath"
	"time"

	"r6/server/internal/privatetabs"
)

type tabRequest struct {
	id     string
	views  privatetabs.Views
	change privatetabs.Mutation
}

func (in *tabRequest) read(w http.ResponseWriter, r *http.Request) bool {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return false
	}
	in.id = r.PathValue("tab")
	if in.id == "" {
		if !readRequest(w, r, &in.views) {
			return false
		}
		if !uuid.MatchString(in.views.ClientID) || in.views.Open == nil || len(in.views.Open) > privatetabs.MaxTabs {
			fault(w, errInvalid)
			return false
		}
		for _, id := range in.views.Open {
			if !uuid.MatchString(id) {
				fault(w, errInvalid)
				return false
			}
		}
		return true
	}
	if !uuid.MatchString(in.id) {
		fault(w, errInvalid)
		return false
	}
	if r.Method != http.MethodPost {
		return true
	}
	// Includes the base64 envelope of a 64 MiB snapshot.
	const maxBody = 96 << 20
	if r.ContentLength > maxBody {
		fault(w, errTooLarge)
		return false
	}
	err := json.UnmarshalRead(http.MaxBytesReader(w, r.Body, maxBody), &in.change, json.RejectUnknownMembers(true))
	var tooLarge *http.MaxBytesError
	if errors.As(err, &tooLarge) || len(in.change.Data) > privatetabs.MaxBytes {
		fault(w, errTooLarge)
		return false
	}
	if err != nil || !uuid.MatchString(in.change.ClientID) || !in.change.Valid() {
		fault(w, errInvalid)
		return false
	}
	return true
}

func (s *server) privateTabs(w http.ResponseWriter, r *http.Request) {
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	var in tabRequest
	if !in.read(w, r) {
		return
	}
	s.workspaceWrites.RLock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.RUnlock()
		return
	}
	result, err := s.accessPrivateTabs(r, in)
	s.workspaceWrites.RUnlock()
	switch {
	case errors.Is(err, privatetabs.ErrGone):
		fail(w, http.StatusGone, err.Error())
	case errors.Is(err, privatetabs.ErrLocked):
		fail(w, http.StatusLocked, err.Error())
	case errors.Is(err, privatetabs.ErrConflict):
		fault(w, errConflict)
	case errors.Is(err, privatetabs.ErrFull):
		fault(w, errStorage)
	case err != nil:
		readFault(w, r, err)
	default:
		writeJSON(w, http.StatusOK, result)
	}
}

// A viewer can write private notes, but cannot promote one into the shared root.
func (s *server) accessPrivateTabs(r *http.Request, in tabRequest) (any, error) {
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		return nil, err
	}
	if !ws.Published {
		return nil, errConflict
	}
	if in.change.Action == "seal" && (ws.Role == "viewer" || ws.DocumentID != "") {
		return nil, errReadOnly
	}
	ctx := r.Context()
	db, err := existingDB(ctx, filepath.Join(s.root, ws.SourceID))
	if err != nil {
		return nil, err
	}
	defer db.Close()
	scope := privatetabs.Scope{Workspace: ws.ID, Author: current(r)}
	if in.id == "" {
		return scope.List(ctx, db, in.views, time.Now())
	}
	if r.Method != http.MethodPost {
		return scope.Read(ctx, db, in.id)
	}
	size := int64(len(in.change.Data))
	if *in.change.Base == 0 {
		size += privatetabs.ReceiptBytes
	}
	release, limit := s.reserveBytes(ctx, ws.OrganizationID, size)
	// At quota a replacement can still shrink the snapshot. Reserve zero
	// and let the transaction compare the actual growth with this budget.
	if errors.Is(limit, errStorage) && *in.change.Base > 0 && size > 0 {
		size = 0
		release, limit = s.reserveBytes(ctx, ws.OrganizationID, size)
	}
	if limit != nil {
		if !errors.Is(limit, errStorage) {
			return nil, limit
		}
		size = -1 // A lost receipt may be replayed without growing storage.
	}
	result, delta, err := scope.Apply(ctx, db, in.id, in.change, size)
	if release != nil {
		release(delta)
	}
	return result, err
}
