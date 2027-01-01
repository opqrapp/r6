package main

import (
	"context"
	"log"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"r6/server/internal/canonical"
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

func organizationName(raw string) string {
	name := canonical.NFC(strings.TrimSpace(raw))
	if !validWorkspaceName(name) || len(name) > 180 || strings.HasPrefix(name, ".") || strings.Contains(name, ":") {
		return ""
	}
	return name
}

func (s *server) changeOrganization(w http.ResponseWriter, r *http.Request) {
	org, target := r.PathValue("organization"), r.PathValue("member")
	block := r.Method == "DELETE" && target != "" && r.URL.RawQuery == "block=1"
	if (!block && r.URL.RawQuery != "") || (r.Method != "POST" && !uuid.MatchString(org)) ||
		(target != "" && !uuid.MatchString(target)) {
		fault(w, errInvalid)
		return
	}
	var name, expected string
	var role struct {
		Expected string `json:"expected"`
		Role     string `json:"role"`
	}
	switch r.Method {
	case "PUT":
		if !readRequest(w, r, &role) {
			return
		}
	case "POST":
		var in struct {
			Name string `json:"name"`
		}
		if !readRequest(w, r, &in) {
			return
		}
		if name = organizationName(in.Name); name == "" {
			fault(w, errInvalid)
			return
		}
	case "PATCH":
		var in struct {
			Expected string `json:"expected"`
			Name     string `json:"name"`
		}
		if !readRequest(w, r, &in) {
			return
		}
		expected, name = organizationName(in.Expected), organizationName(in.Name)
		if expected == "" || name == "" {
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
	case r.Method == "PATCH":
		result, err = s.catalog.RenameOrganization(r.Context(), current(r), org, expected, name)
	case r.Method == "DELETE" && target == "":
		err = s.catalog.DeleteOrganizationAndNotify(r.Context(), current(r), org, func(source string) {
			if uuid.MatchString(source) {
				s.presence.remove(source, "", "")
				s.notifyWorkspace(filepath.Join(s.root, source))
			}
		})
	default:
		var change catalog.MembershipChange
		if r.Method == "PUT" {
			change, err = s.catalog.ChangeMemberRole(r.Context(), current(r), org, target, role.Expected, role.Role)
		} else if block {
			err = catalog.ErrReadOnly
		} else {
			change, err = s.catalog.RemoveMember(r.Context(), current(r), org, target)
		}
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

func (s *server) listOrganizationSpaces(w http.ResponseWriter, r *http.Request) {
	org := r.PathValue("organization")
	if !uuid.MatchString(org) || r.URL.RawQuery != "" || r.ContentLength != 0 {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	if s.session(w, r) != current(r) {
		return
	}
	list, err := s.catalog.OrganizationSpaces(r.Context(), current(r), org)
	if err != nil {
		readFault(w, r, err)
		return
	}
	result := list[:0]
	hasManagedSpaces := false
	ready := s.publication(r)
	for _, space := range list {
		// Unpublished registrations block deletion but their details stay hidden.
		hasManagedSpaces = hasManagedSpaces || space.Managed
		ok, err := ready(space.ID)
		if err != nil {
			readFault(w, r, err)
			return
		}
		if ok {
			result = append(result, space)
		}
	}
	writeJSON(w, http.StatusOK, struct {
		Spaces           []catalog.OrganizationSpace `json:"spaces"`
		HasManagedSpaces bool                        `json:"hasManagedSpaces"`
	}{result, hasManagedSpaces})
}

func (s *server) reviewOrRemoveMember(w http.ResponseWriter, r *http.Request) {
	org, target := r.PathValue("organization"), r.PathValue("member")
	if !uuid.MatchString(org) || !uuid.MatchString(target) || r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	var in struct {
		Block    bool   `json:"block"`
		Revision string `json:"revision"`
	}
	if !readRequest(w, r, &in) {
		return
	}
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	var result any
	var err error
	if in.Revision == "" {
		result, err = s.catalog.ReviewRemoval(r.Context(), current(r), org, target, in.Block)
	} else {
		var change catalog.MembershipChange
		change, err = s.catalog.CommitRemoval(r.Context(), current(r), org, target, in.Block, in.Revision)
		if err == nil {
			s.applyMembershipChange(r.Context(), org, change)
			result = organizationRoster{change.Members}
		}
	}
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	writeJSON(w, http.StatusOK, result)
}
