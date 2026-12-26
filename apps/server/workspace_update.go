package main

import (
	"net/http"
	"path/filepath"
	"strings"
)

func (s *server) updateWorkspace(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("workspace")
	var patch struct {
		Name     *string `json:"name"`
		Deleted  *bool   `json:"deleted"`
		Revision *int64  `json:"revision"`
	}
	if !readRequest(w, r, &patch) {
		return
	}
	if !uuid.MatchString(id) || r.URL.RawQuery != "" || patch.Revision == nil || *patch.Revision < 0 ||
		(patch.Name == nil) == (patch.Deleted == nil) {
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
	ws, err := s.catalog.UpdateWorkspace(r.Context(), current(r), id, *patch.Revision, name, patch.Deleted, s.localOnly, s.publication(r))
	if err == nil && ws.Deleted {
		s.presence.remove(id, "", "")
		s.notifyWorkspace(filepath.Join(s.root, id))
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, 200, ws)
}
