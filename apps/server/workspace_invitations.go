package main

import (
	"net/http"
	"path/filepath"
	"time"

	"r6/server/internal/catalog"
)

const (
	sentWorkspaceInvitations     = "/v1/workspaces/{workspace}/invitations"
	receivedWorkspaceInvitations = "/v1/workspace-invitations"
)

func (s *server) registerWorkspaceInvitations() {
	s.mux.HandleFunc("GET "+sentWorkspaceInvitations, s.listWorkspaceInvitations)
	s.mux.HandleFunc("POST "+sentWorkspaceInvitations, s.sendInvitation)
	s.mux.HandleFunc("POST "+sentWorkspaceInvitations+"/{invitation}/resend", s.sendInvitation)
	s.mux.HandleFunc("DELETE "+sentWorkspaceInvitations+"/{invitation}", s.resolveWorkspaceInvitation)
	s.mux.HandleFunc("DELETE "+receivedWorkspaceInvitations+"/{invitation}", s.resolveWorkspaceInvitation)
	s.mux.HandleFunc("POST "+receivedWorkspaceInvitations+"/{invitation}/accept", s.resolveWorkspaceInvitation)
}

func (s *server) listWorkspaceInvitations(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" || r.ContentLength != 0 {
		fault(w, errInvalid)
		return
	}
	var list invitationList
	s.workspaceWrites.RLock()
	ws, err := s.managedPublishedWorkspace(r)
	if err == nil {
		list.Invitations, err = s.catalog.WorkspaceInvitations(r.Context(), current(r), ws.ID, time.Now())
	}
	s.workspaceWrites.RUnlock()
	if err != nil {
		readFault(w, r, err)
		return
	}
	if s.developmentLinks != nil {
		s.developmentLinks.failures.annotate(list.Invitations)
	}
	writeJSON(w, http.StatusOK, list)
}

func (s *server) resolveWorkspaceInvitation(w http.ResponseWriter, r *http.Request) {
	workspace, id := r.PathValue("workspace"), r.PathValue("invitation")
	if r.URL.RawQuery != "" || r.ContentLength != 0 || !uuid.MatchString(id) || (workspace != "" && !uuid.MatchString(workspace)) {
		fault(w, errInvalid)
		return
	}
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	var err error
	switch {
	case workspace != "":
		if _, err = s.managedPublishedWorkspace(r); err == nil {
			err = s.catalog.CancelWorkspaceInvitation(r.Context(), current(r), workspace, id)
		}
	case r.Method == http.MethodDelete:
		err = s.catalog.DeclineWorkspaceInvitation(r.Context(), current(r), id, time.Now())
	default:
		check := func(source string) (bool, error) {
			if !uuid.MatchString(source) {
				return false, errInvalid
			}
			return published(r.Context(), filepath.Join(s.root, source))
		}
		var change catalog.GrantChange
		workspace, change, err = s.catalog.AcceptWorkspaceInvitation(r.Context(), current(r), id, time.Now(), check)
		if err == nil && change.Changed {
			s.presence.remove(workspace, change.UserID, "")
			s.notifyWorkspace(filepath.Join(s.root, workspace))
		}
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
