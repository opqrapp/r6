package main

import (
	"net/http"
	"path/filepath"
	"time"

	"r6/server/internal/catalog"
	"r6/server/internal/publications"
)

func (s *server) webVersions(r *http.Request) catalog.WebVersions {
	return func(id string) (string, int, int, error) {
		db, err := existingDB(r.Context(), filepath.Join(s.root, id))
		if err != nil {
			return "", 0, 0, err
		}
		defer db.Close()
		return publications.ActiveVersions(r.Context(), db, time.Now().Unix())
	}
}

func (s *server) managementInbox(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	items, err := s.catalog.ManagementInbox(r.Context(), current(r), s.webVersions(r))
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, 200, struct {
		Transfers []catalog.ManagementOffer `json:"transfers"`
	}{items})
}

func (s *server) manageWorkspace(w http.ResponseWriter, r *http.Request) {
	var change catalog.ManagementChange
	if !readRequest(w, r, &change) {
		return
	}
	id := r.PathValue("workspace")
	if !uuid.MatchString(id) || !uuid.MatchString(change.OrganizationID) || r.URL.RawQuery != "" || len(change.Revision) == 0 || len(change.Revision) > 128 {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.workspaceWrites.Lock()
	defer s.workspaceWrites.Unlock()
	if s.session(w, r) != current(r) {
		return
	}
	// Rebuild both quotas on next use. No reservations can be charged to the
	// former organization while the workspace moves between the two accounts.
	var from, to string
	if change.Action == catalog.AcceptManagement {
		s.quota.mu.Lock()
		defer s.quota.mu.Unlock()
	}
	check := func(source, dest string) error {
		for _, org := range []string{source, dest} {
			if u := s.quota.usage[org]; u != nil && u.pending != 0 {
				return catalog.ErrConflict
			}
		}
		ids, err := s.catalog.WorkspaceProjections(r.Context(), source)
		if err != nil {
			return err
		}
		aliases, ok := ids[id]
		if !ok {
			return catalog.ErrConflict
		}
		spaces, err := s.catalog.WorkspaceProjections(r.Context(), dest)
		if err != nil {
			return err
		}
		spaces[id] = aliases
		if _, err = s.countWorkspaceBytes(r.Context(), spaces); err != nil {
			return err
		}
		from, to = source, dest
		return nil
	}
	var review catalog.ManagementReview
	if err := s.catalog.Manage(r.Context(), current(r), id, change, s.publication(r), check, s.webVersions(r), &review); err != nil {
		if review.Private > 0 {
			writeJSON(w, 409, struct {
				Error string `json:"error"`
			}{"private-publication"})
			return
		}
		fault(w, err)
		return
	}
	if change.Action == catalog.AcceptManagement {
		delete(s.quota.usage, from)
		delete(s.quota.usage, to)
		s.presence.remove(id, "", "")
		s.notifyWorkspace(filepath.Join(s.root, id))
	}
	if change.Action == catalog.ReviewManagement {
		writeJSON(w, 200, review)
		return
	}
	writeJSON(w, 200, struct {
		OK bool `json:"ok"`
	}{true})
}
