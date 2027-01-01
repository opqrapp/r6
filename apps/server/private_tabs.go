package main

import (
	"bytes"
	"encoding/json/v2"
	"errors"
	"math"
	"net/http"
	"path/filepath"
	"strings"
	"time"
	"unicode"

	"r6/server/internal/privatetabs"
)

type tabRequest struct {
	id     string
	views  privatetabs.Views
	change privatetabs.Mutation
}

func (in *tabRequest) read(w http.ResponseWriter, r *http.Request) bool {
	if r.URL.RawQuery != "" && (r.URL.RawQuery != "assets=1" || r.PathValue("tab") == "") {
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
		if folder := in.views.Folder; folder != nil {
			if !uuid.MatchString(folder.ID) || (folder.Parent != "" && (!uuid.MatchString(folder.Parent) || folder.Parent == folder.ID)) ||
				folder.Revision < 0 || folder.Revision == math.MaxInt64 ||
				strings.TrimSpace(folder.Name) == "" || len(folder.Name) > 1024 || folder.Name == "." || folder.Name == ".." ||
				strings.ContainsAny(folder.Name, "/\\") || strings.IndexFunc(folder.Name, func(r rune) bool {
				return unicode.IsControl(r) || unicode.Is(unicode.Cf, r)
			}) >= 0 {
				fault(w, errInvalid)
				return false
			}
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
	var result any
	err := s.withRepairs(r.Context(), func() error {
		s.workspaceWrites.RLock()
		defer s.workspaceWrites.RUnlock()
		if s.session(w, r) != current(r) {
			return errResponded
		}
		var err error
		result, err = s.accessPrivateTabs(w, r, in)
		return err
	})
	switch {
	case errors.Is(err, errResponded):
		return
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
func (s *server) accessPrivateTabs(w http.ResponseWriter, r *http.Request, in tabRequest) (any, error) {
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		return nil, err
	}
	if err := s.checkSyncOrigin(r, ws); err != nil {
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
		index, err := scope.List(ctx, db, in.views, time.Now())
		index.PrivateAssets = s.objects != nil && r.Header.Get("X-Private-Assets") == "1"
		return index, err
	}
	compact := r.URL.RawQuery == "assets=1"
	if compact && s.objects == nil {
		return nil, errConflict
	}
	owner := privateScope(ws.ID, current(r), in.id)
	if r.Method != http.MethodPost {
		snapshot, err := scope.Read(ctx, db, in.id)
		if err == nil {
			snapshot.Data, err = s.expandPrivateArchive(ctx, filepath.Join(s.root, ws.SourceID), owner, snapshot.Data, compact)
		}
		return snapshot, err
	}
	if in.change.Action == "write" {
		raw := in.change.Data
		in.change.Data, err = s.storePrivateArchive(w, r, ws, owner, raw, compact)
		if err != nil {
			return nil, err
		}
		if s.objects != nil {
			in.change.Original = raw
		} else if bytes.Contains(raw, []byte(`"files"`)) {
			// After disabling R2 a replay may still match an externalized receipt.
			in.change.Original, _ = splitPrivateArchive(raw, func(asset, []byte) error { return nil })
		}
	}
	size := int64(len(in.change.Data))
	if *in.change.Base == 0 {
		size += privatetabs.ReceiptBytes
	}
	budget, release, limit := s.reserveRange(ctx, ws.OrganizationID, 0, size)
	if limit != nil {
		if !errors.Is(limit, errStorage) {
			return nil, limit
		}
		budget = -1 // A lost receipt may be replayed without growing storage.
	}
	result, delta, err := scope.Apply(ctx, db, in.id, in.change, budget)
	if release != nil {
		release(delta)
	}
	return result, err
}
