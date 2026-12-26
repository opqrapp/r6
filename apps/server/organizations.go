package main

import (
	"context"
	"log"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"golang.org/x/text/unicode/norm"

	"r6/server/internal/catalog"
)

type organizationRoster struct {
	Members []catalog.OrganizationMember `json:"members"`
}

func (s *server) listOrganizationMembers(w http.ResponseWriter, r *http.Request) {
	org := r.PathValue("organization")
	if !uuid.MatchString(org) || r.URL.RawQuery != "" || r.ContentLength != 0 {
		fault(w, errInvalid)
		return
	}
	members, err := s.catalog.OrganizationMembers(r.Context(), current(r), org)
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, organizationRoster{members})
}

func (s *server) changeOrganization(w http.ResponseWriter, r *http.Request) {
	org, target := r.PathValue("organization"), r.PathValue("member")
	if r.URL.RawQuery != "" || (r.Method != "POST" && !uuid.MatchString(org)) ||
		(target != "" && !uuid.MatchString(target)) {
		fault(w, errInvalid)
		return
	}
	var name, email string
	switch r.Method {
	case "POST":
		var in struct {
			Name string `json:"name"`
		}
		if !readRequest(w, r, &in) {
			return
		}
		name = norm.NFC.String(strings.TrimSpace(in.Name))
		if !validWorkspaceName(name) || len(name) > 180 || strings.HasPrefix(name, ".") || strings.Contains(name, ":") {
			fault(w, errInvalid)
			return
		}
	case "PUT":
		if !s.limits.accept("invite:"+current(r), 60) {
			limited(w)
			return
		}
		var in struct {
			Email string `json:"email"`
		}
		if !readRequest(w, r, &in) {
			return
		}
		email = strings.TrimSpace(in.Email)
		if !validInvitationEmail(email) {
			fault(w, errInvalid)
			return
		}
	case "DELETE":
		if r.ContentLength != 0 {
			fault(w, errInvalid)
			return
		}
	}

	// A slow request must not hold the lock or outlive a logout.
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	var result any
	var err error
	switch {
	case r.Method == "POST":
		result, err = s.catalog.CreateOrganization(r.Context(), current(r), name)
	case r.Method == "DELETE" && target == "":
		err = s.catalog.DeleteOrganization(r.Context(), current(r), org)
	default:
		var change catalog.MembershipChange
		change, err = s.catalog.ChangeMembership(r.Context(), current(r), org, email, target)
		if err == nil {
			s.applyMembershipChange(r.Context(), org, change)
			if target != current(r) {
				result = organizationRoster{change.Members}
			}
		}
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	if result == nil {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *server) applyMembershipChange(ctx context.Context, org string, change catalog.MembershipChange) {
	// Bound cleanup across all affected workspaces, even if the caller disconnects.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
	defer cancel()
	for source, aliases := range change.Workspaces {
		if !uuid.MatchString(source) {
			log.Print("invalid workspace identifier in organization")
			continue
		}
		s.presence.remove(source, change.UserID, "")
		s.notifyWorkspace(filepath.Join(s.root, source))
		ws := catalog.Workspace{OrganizationID: org, SourceID: source}
		if err := s.dropProjections(ctx, ws, aliases); err != nil {
			log.Printf("discarding superseded document streams: %v", err)
		}
	}
}
