package main

import (
	"database/sql"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"unicode"

	"r6/server/internal/catalog"
)

type workspacePage struct {
	Workspaces []catalog.Workspace `json:"workspaces"`
	NextCursor string              `json:"nextCursor,omitempty"`
}

func (s *server) list(w http.ResponseWriter, r *http.Request) {
	q, err := url.ParseQuery(r.URL.RawQuery)
	after, ok := number(r, "after")
	if err != nil || !ok || after > 1_000_000 ||
		(q.Has("trash") && (len(q["trash"]) != 1 || q.Get("trash") != "1")) ||
		(q.Has("organization") && (len(q["organization"]) != 1 || !uuid.MatchString(q.Get("organization")))) {
		fault(w, errInvalid)
		return
	}
	for key := range q {
		if key != "organization" && key != "after" && key != "trash" {
			fault(w, errInvalid)
			return
		}
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	candidates, err := s.catalog.Candidates(r.Context(), current(r), q.Get("organization"), after)
	if err != nil {
		fault(w, err)
		return
	}
	out := workspacePage{Workspaces: []catalog.Workspace{}}
	if len(candidates) > catalog.PageSize {
		candidates = candidates[:catalog.PageSize]
		// Advance by candidate count so the cursor never reveals an unpublished UUID.
		out.NextCursor = strconv.FormatInt(after+catalog.PageSize, 10)
	}
	defaults := make(map[string]string)
	for _, ws := range candidates {
		if ws.Deleted != q.Has("trash") {
			continue
		}
		ws.Published, err = s.publication(r)(ws.ID)
		if err != nil {
			fault(w, err)
			return
		}
		if !ws.Published && (!s.localOnly || ws.RegisteredBy != current(r)) {
			continue
		}
		if !ws.Deleted {
			primary, found := defaults[ws.OrganizationID]
			if !found {
				primary, _, err = s.catalog.DefaultInOrganization(r.Context(), ws.OrganizationID, s.localOnly, s.publication(r))
				if err != nil {
					fault(w, err)
					return
				}
				defaults[ws.OrganizationID] = primary
			}
			ws.IsDefault = ws.ID == primary
		}
		out.Workspaces = append(out.Workspaces, ws)
	}
	writeJSON(w, 200, out)
}

func validWorkspaceName(name string) bool {
	return name != "" && len(name) <= 255 && name != "." && name != ".." &&
		!strings.ContainsAny(name, "/\\") && strings.IndexFunc(name, func(c rune) bool {
		return unicode.IsControl(c) || unicode.Is(unicode.Cf, c)
	}) < 0
}

func (s *server) register(w http.ResponseWriter, r *http.Request) {
	var input catalog.Registration
	if !readRequest(w, r, &input) {
		return
	}
	input.Name = strings.TrimSpace(input.Name)
	if !uuid.MatchString(input.RequestID) || !uuid.MatchString(input.OrganizationID) ||
		!validWorkspaceName(input.Name) {
		fault(w, errInvalid)
		return
	}
	id, err := s.catalog.Register(r.Context(), current(r), input)
	if err != nil {
		fault(w, err)
		return
	}
	s.describe(w, r, id)
}

func (s *server) details(w http.ResponseWriter, r *http.Request) {
	s.describe(w, r, r.PathValue("workspace"))
}

func (s *server) describe(w http.ResponseWriter, r *http.Request, id string) {
	ws, err := s.workspace(r, id, true)
	if err != nil {
		fault(w, err)
		return
	}
	primary, _, err := s.catalog.DefaultInOrganization(r.Context(), ws.OrganizationID, s.localOnly, s.publication(r))
	if err != nil {
		fault(w, err)
		return
	}
	ws.IsDefault = ws.ID == primary
	ws.CanManage = ws.CanManage && (ws.Published || s.localOnly)
	writeJSON(w, 200, ws)
}

// Neither a UUID nor a registration receipt grants access. An unpublished
// workspace is visible only to its registrant while they are still a member.
func (s *server) workspace(r *http.Request, id string, details bool) (catalog.Workspace, error) {
	if !uuid.MatchString(id) {
		return catalog.Workspace{}, errInvalid
	}
	user := current(r)
	ws, err := s.catalog.Workspace(r.Context(), user, id)
	if err != nil {
		return ws, err
	}
	if details || ws.RegisteredBy != user {
		ws.Published, err = published(r.Context(), filepath.Join(s.root, id))
		if err != nil {
			return ws, err
		}
		if !ws.Published && ws.RegisteredBy != user {
			return ws, sql.ErrNoRows
		}
	}
	return ws, nil
}

func (s *server) directory(w http.ResponseWriter, r *http.Request) string {
	ws, err := s.workspace(r, r.PathValue("workspace"), false)
	if err != nil {
		fault(w, err)
		return ""
	}
	return filepath.Join(s.root, ws.ID)
}

func (s *server) recheck(w http.ResponseWriter, r *http.Request) bool {
	return s.session(w, r) == current(r) && s.directory(w, r) != ""
}
