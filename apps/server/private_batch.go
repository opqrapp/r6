package main

import (
	"database/sql"
	"encoding/json/v2"
	"errors"
	"net/http"
	"os"
	"path/filepath"

	"r6/server/internal/privatetabs"
)

const privateBatchLimit = 1024

func (s *server) registerPrivateBatch(prefix string) {
	s.mux.HandleFunc("POST "+prefix+"private-tabs/{tab}/assets", s.measureTraffic(personalFile, s.privateBatch))
}

func (s *server) privateBatch(w http.ResponseWriter, r *http.Request) {
	tab := r.PathValue("tab")
	if r.URL.RawQuery != "" || !uuid.MatchString(tab) {
		fault(w, errInvalid)
		return
	}
	if s.objects == nil {
		fault(w, sql.ErrNoRows)
		return
	}
	if !reserveSlot(w, r, s.privateAssetSlots) {
		return
	}
	defer func() { <-s.privateAssetSlots }()
	s.transfers.Add(1)
	defer s.transfers.Add(-1)
	var items []asset
	err := json.UnmarshalRead(http.MaxBytesReader(w, r.Body, 128<<10), &items, json.RejectUnknownMembers(true))
	var tooLarge *http.MaxBytesError
	if errors.As(err, &tooLarge) || len(items) > privateBatchLimit {
		fault(w, errTooLarge)
		return
	}
	if err != nil || len(items) == 0 {
		fault(w, errInvalid)
		return
	}
	remaining := int64(privatetabs.MaxBytes)
	seen := make(map[string]bool, len(items))
	for _, item := range items {
		if !hash.MatchString(item.Hash) || seen[item.Hash] || item.Size == nil || *item.Size < 0 || *item.Size > remaining {
			fault(w, errInvalid)
			return
		}
		seen[item.Hash] = true
		remaining -= *item.Size
	}
	s.workspaceWrites.RLock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.RUnlock()
		return
	}
	missing, err := s.missingPrivateAssets(r, tab, items)
	s.workspaceWrites.RUnlock()
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, missing)
}

// Like HEAD, include already staged files so a rate-limited upload can resume
// before the tab has its first committed snapshot.
func (s *server) missingPrivateAssets(r *http.Request, tab string, items []asset) ([]string, error) {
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
	dir := filepath.Join(s.root, ws.SourceID)
	scope := privateScope(ws.ID, current(r), tab)
	missing := []string{}
	for _, item := range items {
		if err := r.Context().Err(); err != nil {
			return nil, err
		}
		_, path := privateAssetPaths(dir, scope, item.Hash)
		err := checkAssetFile(path, *item.Size)
		if err == nil {
			err = verifyTransferAsset(path, item)
		}
		if errors.Is(err, errMissing) || errors.Is(err, os.ErrNotExist) {
			missing = append(missing, item.Hash)
		} else if err != nil {
			return nil, err
		}
	}
	return missing, nil
}
