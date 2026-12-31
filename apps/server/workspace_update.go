package main

import (
	"errors"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
)

func (s *server) updateWorkspace(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("workspace")
	var patch struct {
		Token    string  `json:"token"`
		Name     *string `json:"name"`
		Deleted  *bool   `json:"deleted"`
		Revision *int64  `json:"revision"`
	}
	if !readRequest(w, r, &patch) {
		return
	}
	if !uuid.MatchString(id) || r.URL.RawQuery != "" || patch.Revision == nil || *patch.Revision < 0 ||
		(patch.Name == nil) == (patch.Deleted == nil) ||
		(patch.Token != "" && (patch.Deleted == nil || !hash.MatchString(patch.Token))) {
		fault(w, errInvalid)
		return
	}
	var name string
	if patch.Name != nil {
		name = strings.TrimSpace(*patch.Name)
		if !validWorkspaceName(name) {
			fault(w, errInvalid)
			return
		}
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	if patch.Token != "" {
		if err := s.checkWorkspaceArchive(r.Context(), current(r), id, patch.Token, *patch.Deleted); err != nil {
			s.workspaceWrites.Unlock()
			fault(w, err)
			return
		}
	}
	ws, err := s.catalog.UpdateWorkspace(r.Context(), current(r), id, *patch.Revision, name, patch.Deleted, s.localOnly, s.publication(r))
	if err == nil && ws.Deleted {
		s.presence.remove(id, "", "")
		dir := filepath.Join(s.root, id)
		s.notifyWorkspace(dir)
		db, cleanErr := existingDB(r.Context(), dir)
		if cleanErr == nil {
			cleanErr = s.prunePublications(r.Context(), db, ws.OrganizationID, true)
			db.Close()
		}
		// Catalog revocation is already durable. A failed cleanup is retried on quota reconstruction.
		if cleanErr != nil && !errors.Is(cleanErr, os.ErrNotExist) {
			log.Printf("retiring web copies: %v", cleanErr)
		}
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, 200, ws)
}
