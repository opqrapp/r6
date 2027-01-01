package main

import (
	"context"
	"database/sql"
	"encoding/json/jsontext"
	"encoding/json/v2"
	"errors"
	"net/http"
	"net/url"
	"os"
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

func workspaceCursor(q url.Values) (catalog.WorkspaceCursor, bool) {
	var cursor catalog.WorkspaceCursor
	if !q.Has("after") {
		return cursor, true
	}
	if len(q["after"]) != 1 {
		return cursor, false
	}
	raw := q.Get("after")
	key, current := strings.CutPrefix(raw, "w")
	if !current {
		offset, err := strconv.ParseInt(raw, 10, 64)
		cursor.LegacyOffset = offset
		return cursor, err == nil && offset >= 0 && offset <= 1_000_000
	}
	order, alias, hasAlias := strings.Cut(key, ".")
	row, err := strconv.ParseInt(order, 10, 64)
	if err != nil || row <= 0 || order != strconv.FormatInt(row, 10) || (hasAlias && !uuid.MatchString(alias)) {
		return cursor, false
	}
	return catalog.WorkspaceCursor{RegistrationOrder: row, Alias: alias}, true
}

func (s *server) list(w http.ResponseWriter, r *http.Request) {
	q, err := url.ParseQuery(r.URL.RawQuery)
	after, ok := workspaceCursor(q)
	if err != nil || !ok ||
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
		readFault(w, r, err)
		return
	}
	out := workspacePage{Workspaces: []catalog.Workspace{}}
	if len(candidates) > catalog.PageSize {
		candidates = candidates[:catalog.PageSize]
		// Never include the source UUID, even when the entire page is unpublished.
		last := candidates[len(candidates)-1]
		out.NextCursor = "w" + strconv.FormatInt(last.RegistrationOrder, 10)
		if last.DocumentID != "" {
			out.NextCursor += "." + last.ID
		}
	}
	defaults := make(map[string]string)
	for _, ws := range candidates {
		if ws.Deleted != q.Has("trash") {
			continue
		}
		err = s.describePublication(r.Context(), &ws)
		if err != nil {
			readFault(w, r, err)
			return
		}
		if !ws.Published && (!s.localOnly || ws.RegisteredBy != current(r)) {
			continue
		}
		if ws.CanManage && !ws.Deleted {
			primary, found := defaults[ws.OrganizationID]
			if !found {
				primary, _, err = s.catalog.DefaultInOrganization(r.Context(), ws.OrganizationID, s.localOnly, s.publication(r))
				if err != nil {
					readFault(w, r, err)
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
	var body struct {
		OrganizationID string         `json:"organizationID"`
		Name           string         `json:"name"`
		RequestID      string         `json:"requestID"`
		Access         jsontext.Value `json:"access"`
	}
	if !readAccessRequest(w, r, &body) {
		return
	}
	input := catalog.Registration{OrganizationID: body.OrganizationID, Name: body.Name, RequestID: body.RequestID}
	if body.Access != nil {
		if body.Access.Kind() != '[' || json.Unmarshal(body.Access, &input.Access, json.RejectUnknownMembers(true)) != nil || !validAccess(input.Access, false) || (s.localOnly && len(input.Access) != 0) {
			fail(w, http.StatusBadRequest, catalog.ErrRegistrationRejected.Error())
			return
		}
		if len(input.Access) > 0 && !s.limits.accept("invite:"+current(r), 60) {
			limited(w)
			return
		}
	}
	input.Name = strings.TrimSpace(input.Name)
	if !uuid.MatchString(input.RequestID) || !uuid.MatchString(input.OrganizationID) ||
		!validWorkspaceName(input.Name) {
		fault(w, errInvalid)
		return
	}
	// The body may have been in flight when this device logged out.
	s.workspaceWrites.RLock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.RUnlock()
		return
	}
	id, err := s.catalog.Register(r.Context(), current(r), input)
	s.workspaceWrites.RUnlock()
	if errors.Is(err, catalog.ErrRegistrationRejected) {
		switch {
		case errors.Is(err, sql.ErrNoRows):
			fail(w, http.StatusNotFound, catalog.ErrRegistrationRejected.Error())
			return
		case errors.Is(err, catalog.ErrConflict):
			fail(w, http.StatusConflict, catalog.ErrRegistrationRejected.Error())
			return
		}
	}
	if err != nil {
		fault(w, err)
		return
	}
	s.describe(w, r, id, "")
}

func (s *server) details(w http.ResponseWriter, r *http.Request) {
	s.describe(w, r, r.PathValue("workspace"), "")
}

func (s *server) describe(w http.ResponseWriter, r *http.Request, id, companyID string) {
	ws, err := s.workspace(r, id, true)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if ws.CanManage {
		primary, _, err := s.catalog.DefaultInOrganization(r.Context(), ws.OrganizationID, s.localOnly, s.publication(r))
		if err != nil {
			readFault(w, r, err)
			return
		}
		ws.IsDefault = ws.ID == primary
	}
	ws.CanManage = ws.CanManage && (ws.Published || s.localOnly)
	writeJSON(w, 200, struct {
		catalog.Workspace
		StarterCompanyID string `json:"starterCompanyID,omitempty"`
	}{ws, companyID})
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
	if details || ws.RegisteredBy != user || !ws.CanManage {
		err = s.describePublication(r.Context(), &ws)
		if err != nil {
			return ws, err
		}
		if !ws.Published && (ws.RegisteredBy != user || !ws.CanManage) {
			return ws, sql.ErrNoRows
		}
	}
	return ws, nil
}

// Document projections never disclose the source workspace name, parent
// folder, default status or workspace metadata revisions.
func (s *server) describePublication(ctx context.Context, ws *catalog.Workspace) error {
	if !uuid.MatchString(ws.SourceID) {
		return errInvalid
	}
	dir := filepath.Join(s.root, ws.SourceID)
	if ws.DocumentID == "" {
		var err error
		ws.Published, err = published(ctx, dir)
		// The first event may have committed before the catalog was confirmed.
		if err == nil && ws.Published && ws.PendingAccess {
			return s.catalog.ConfirmAccess(ctx, ws.SourceID)
		}
		return err
	}
	ws.Revision = 0
	db, err := existingDB(ctx, dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer db.Close()
	// Document titles do not have a workspace name's byte limit. Keep the
	// account listing bounded without changing the document itself.
	err = db.QueryRowContext(ctx, `SELECT CASE WHEN octet_length(e.name)<=255 THEN e.name ELSE '공유 문서' END
        FROM projections p JOIN entries e ON e.id=p.document
        WHERE p.id=? AND e.id=? AND e.kind='document'`, ws.ID, ws.DocumentID).Scan(&ws.Name)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	ws.Published = err == nil
	return err
}

const syncOrganizationHeader = "X-R6-Workspace-Organization"

// The caller repeats this check under workspaceWrites at commit. Receiving
// a grant in the new organization must not publish an old copy's outbox.
func (s *server) checkSyncOrigin(r *http.Request, ws catalog.Workspace) error {
	if values := r.Header.Values(syncOrganizationHeader); len(values) != 0 {
		if len(values) != 1 || values[0] != ws.OrganizationID {
			return sql.ErrNoRows
		}
		return nil
	}
	if r.Method != http.MethodPost && r.Method != http.MethodPut {
		return nil
	}
	// Existing clients can continue writing to workspaces that never moved.
	moved, err := s.catalog.WasTransferred(r.Context(), ws.SourceID)
	if err != nil {
		return err
	}
	if moved {
		return sql.ErrNoRows
	}
	return nil
}

// Used by sync, comments and assets. Repeated under the write lock
// after receiving the body so a newly read-only client cannot commit.
func (s *server) dataWorkspace(w http.ResponseWriter, r *http.Request) (catalog.Workspace, bool) {
	ws, err := s.workspace(r, r.PathValue("workspace"), false)
	if err == nil {
		err = s.checkSyncOrigin(r, ws)
	}
	if err != nil {
		readFault(w, r, err)
		return ws, false
	}
	if (r.Method == http.MethodPost || r.Method == http.MethodPut) && ws.Role == "viewer" {
		fault(w, errReadOnly)
		return ws, false
	}
	return ws, true
}

func (s *server) recheck(w http.ResponseWriter, r *http.Request) bool {
	if s.session(w, r) != current(r) {
		return false
	}
	_, ok := s.dataWorkspace(w, r)
	return ok
}
