package main

import (
	"database/sql"
	"encoding/base64"
	"errors"
	"net/http"
	"strings"
	"time"

	"r6/server/internal/auth"
	"r6/server/internal/catalog"
)

func (s *server) teamRequest(w http.ResponseWriter, r *http.Request, input any) bool {
	if !s.limits.accept("team/"+current(r), 60) {
		limited(w)
		return false
	}
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return false
	}
	return readRequest(w, r, input) && s.session(w, r) == current(r)
}

func (s *server) createTeam(w http.ResponseWriter, r *http.Request) {
	var input struct {
		Name      string `json:"name"`
		RequestID string `json:"requestID"`
	}
	if !s.teamRequest(w, r, &input) {
		return
	}
	name := strings.TrimSpace(input.Name)
	if !uuid.MatchString(input.RequestID) || !validWorkspaceName(name) {
		fault(w, errInvalid)
		return
	}
	team, err := s.catalog.CreateTeam(r.Context(), current(r), input.RequestID, name)
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, team)
}

func (s *server) inviteTeam(w http.ResponseWriter, r *http.Request) {
	if !s.teamRequest(w, r, &struct{}{}) {
		return
	}
	id := r.PathValue("team")
	if !uuid.MatchString(id) {
		fault(w, errInvalid)
		return
	}
	out, err := s.issueInvite(r, id)
	if errors.Is(err, auth.ErrLimit) {
		limited(w)
		return
	}
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *server) issueInvite(r *http.Request, team string) (auth.InviteCode, error) {
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	if _, err := s.catalog.PreviewTeam(r.Context(), team, current(r)); err != nil {
		return auth.InviteCode{}, err
	}
	return s.invites.Issue(team, current(r), time.Now())
}

func (s *server) readInvite(w http.ResponseWriter, r *http.Request) string {
	var input struct {
		Code string `json:"code"`
	}
	if !s.teamRequest(w, r, &input) {
		return ""
	}
	raw, err := base64.RawURLEncoding.Strict().DecodeString(input.Code)
	if err != nil || len(raw) != 32 || len(input.Code) != 43 {
		fault(w, errInvalid)
		return ""
	}
	return input.Code
}

func (s *server) previewTeam(w http.ResponseWriter, r *http.Request) {
	code := s.readInvite(w, r)
	if code == "" {
		return
	}
	item, ok := s.invites.Lookup(code, false, time.Now())
	if !ok {
		fault(w, sql.ErrNoRows)
		return
	}
	preview, err := s.catalog.PreviewTeam(r.Context(), item.TeamID, item.InviterID)
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, preview)
}

func (s *server) joinTeam(w http.ResponseWriter, r *http.Request) {
	code := s.readInvite(w, r)
	if code == "" {
		return
	}
	team, err := s.acceptInvite(r, code)
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, team)
}

func (s *server) acceptInvite(r *http.Request, code string) (catalog.Team, error) {
	// Removing a member invalidates even a previously issued code. Do not
	// separate the one-use claim from its transaction across a revocation.
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	item, ok := s.invites.Lookup(code, true, time.Now())
	if !ok {
		return catalog.Team{}, sql.ErrNoRows
	}
	team, err := s.catalog.JoinTeam(r.Context(), current(r), item.TeamID, item.InviterID)
	s.invites.Finish(code, err == nil || errors.Is(err, sql.ErrNoRows))
	return team, err
}

func (s *server) teamMembers(w http.ResponseWriter, r *http.Request) {
	team := r.PathValue("team")
	if !uuid.MatchString(team) || r.ContentLength != 0 || r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	list, err := s.catalog.TeamMembers(r.Context(), current(r), team)
	if err != nil {
		fault(w, err)
		return
	}
	if len(list) > catalog.MaxMembers {
		fault(w, errTooLarge)
		return
	}
	writeJSON(w, http.StatusOK, map[string][]catalog.Member{"members": list})
}

func (s *server) removeTeamMember(w http.ResponseWriter, r *http.Request) {
	team, user := r.PathValue("team"), r.PathValue("user")
	if !uuid.MatchString(team) || !uuid.MatchString(user) || r.ContentLength != 0 || r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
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
	ids, removed, err := s.catalog.RemoveTeamMember(r.Context(), team, current(r), user)
	if removed {
		s.invites.RevokeTeam(team)
		for _, id := range ids {
			s.accessChanged(id)
		}
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
