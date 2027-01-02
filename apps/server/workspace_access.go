package main

import (
	"database/sql"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"net/http"
	"path/filepath"
	"strings"

	"r6/server/internal/catalog"
)

func validAccess(entries []catalog.AccessEntry, editing bool) bool {
	if len(entries) > catalog.MaxGrants+catalog.MaxOrganizations {
		return false
	}
	for i, e := range entries {
		if e.Role != "viewer" && e.Role != "editor" {
			return false
		}
		if e.GrantID != "" {
			if !editing || !uuid.MatchString(e.GrantID) || e.OrganizationID != "" || e.Email == "" {
				return false
			}
			continue
		}
		if e.OrganizationID != "" {
			if e.Email != "" || !uuid.MatchString(e.OrganizationID) {
				return false
			}
		} else if !validInvitationEmail(strings.TrimSpace(e.Email)) {
			return false
		}
		entries[i].Email = strings.TrimSpace(e.Email)
		entries[i].Name = ""
	}
	return true
}

func (s *server) workspaceAccess(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" || !uuid.MatchString(r.PathValue("workspace")) {
		fault(w, errInvalid)
		return
	}
	var update *catalog.WorkspaceAccess
	if r.Method == http.MethodPut || r.Method == http.MethodPost {
		var in struct {
			Preview  jsontext.Value        `json:"preview"`
			Revision string                `json:"revision"`
			Access   []catalog.AccessEntry `json:"access"`
		}
		if !readAccessRequest(w, r, &in) {
			return
		}
		var token string
		if (r.Method == http.MethodPut && (json.Unmarshal(in.Preview, &token) != nil || !hash.MatchString(token))) || (r.Method == http.MethodPost && in.Preview != nil) {
			fault(w, errInvalid)
			return
		}
		if !hash.MatchString(in.Revision) || in.Access == nil || !validAccess(in.Access, true) {
			fault(w, errInvalid)
			return
		}
		if !s.limits.accept("invite:"+current(r), 60) {
			limited(w)
			return
		}
		update = &catalog.WorkspaceAccess{Revision: in.Revision, Access: in.Access, Preview: token}
	}
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	out, err := s.applyAccess(r, update)
	s.workspaceWrites.Unlock()
	if r.Method == http.MethodPost && errors.Is(err, catalog.ErrUnregisteredEmail) {
		fail(w, http.StatusNotFound, "recipient-not-registered")
		return
	}
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *server) applyAccess(r *http.Request, update *catalog.WorkspaceAccess) (catalog.WorkspaceAccess, error) {
	ws, err := s.managedPublishedWorkspace(r)
	if err != nil {
		return catalog.WorkspaceAccess{}, err
	}
	out, err := s.catalog.Access(r.Context(), current(r), ws.ID, update, r.Method == http.MethodPost)
	if err == nil && r.Method == http.MethodPut {
		s.presence.remove(ws.ID, "", "")
		s.notifyWorkspace(filepath.Join(s.root, ws.ID))
	}
	return out, err
}

func (s *server) managedPublishedWorkspace(r *http.Request) (catalog.Workspace, error) {
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err == nil && (!ws.CanManage || !ws.Published) {
		err = sql.ErrNoRows
	}
	return ws, err
}
