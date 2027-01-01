package main

import (
	"context"
	"database/sql"
	"errors"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode"

	"r6/server/internal/catalog"
)

type collaboratorList struct {
	Collaborators []catalog.Collaborator `json:"members"`
}

// Validate the exact requested document, including when a guest addresses a
// projection by its public ID. All document-scoped features share this check.
func (s *server) authorizedDocument(r *http.Request, documentID string) (catalog.Workspace, error) {
	ws, db, err := s.openDocument(r, documentID)
	if err == nil {
		err = db.Close()
	}
	return ws, err
}

func (s *server) openDocument(r *http.Request, documentID string) (catalog.Workspace, *sql.DB, error) {
	id := r.PathValue("workspace")
	if !uuid.MatchString(documentID) || !uuid.MatchString(id) {
		return catalog.Workspace{}, nil, errInvalid
	}
	ws, err := s.catalog.Workspace(r.Context(), current(r), id)
	if err != nil {
		return ws, nil, err
	}
	if !uuid.MatchString(ws.SourceID) || (ws.DocumentID != "" && ws.DocumentID != documentID) {
		return ws, nil, sql.ErrNoRows
	}
	db, err := existingDB(r.Context(), filepath.Join(s.root, ws.SourceID))
	if errors.Is(err, os.ErrNotExist) {
		return ws, nil, sql.ErrNoRows
	}
	if err != nil {
		return ws, nil, err
	}
	var exists int
	err = db.QueryRowContext(r.Context(), `SELECT 1 FROM entries WHERE id=?1 AND kind='document'
        AND EXISTS(SELECT 1 FROM events)
        AND (?2='' OR EXISTS(SELECT 1 FROM projections WHERE id=?3 AND document=?1))`,
		documentID, ws.DocumentID, ws.ID).Scan(&exists)
	if err != nil {
		db.Close()
		return ws, nil, err
	}
	ws.Published = true
	return ws, db, nil
}

func (s *server) sharingScope(r *http.Request) (catalog.Workspace, string, error) {
	if document := r.PathValue("document"); document != "" {
		ws, err := s.authorizedDocument(r, document)
		return ws, document, err
	}
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err == nil && !ws.Published {
		err = sql.ErrNoRows
	}
	return ws, ws.DocumentID, err
}

func (s *server) listCollaborators(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	s.workspaceWrites.RLock()
	ws, document, err := s.sharingScope(r)
	var list collaboratorList
	if err == nil {
		list.Collaborators, err = s.catalog.SharingCollaborators(r.Context(), ws, document, current(r))
	}
	s.workspaceWrites.RUnlock()
	if err != nil {
		readFault(w, r, err)
		return
	}
	writeJSON(w, 200, list)
}

func readSharingChange(w http.ResponseWriter, r *http.Request) (catalog.Collaborator, bool) {
	if r.Method == "DELETE" {
		id := r.PathValue("collaborator")
		if !uuid.MatchString(id) || r.ContentLength > 0 {
			fault(w, errInvalid)
			return catalog.Collaborator{}, false
		}
		return catalog.Collaborator{UserID: id}, true
	}
	var in struct {
		Email  string `json:"email"`
		Role   string `json:"role"`
		UserID string `json:"userID"`
	}
	if !readRequest(w, r, &in) {
		return catalog.Collaborator{}, false
	}
	email := strings.TrimSpace(in.Email)
	if !validInvitationEmail(email) || (in.Role != "editor" && in.Role != "viewer") ||
		(in.UserID != "" && !uuid.MatchString(in.UserID)) {
		fault(w, errInvalid)
		return catalog.Collaborator{}, false
	}
	return catalog.Collaborator{Email: email, Role: in.Role, UserID: in.UserID}, true
}

func validInvitationEmail(email string) bool {
	local, domain, found := strings.Cut(email, "@")
	return found && local != "" && domain != "" && !strings.Contains(domain, "@") && len(email) <= 512 &&
		strings.IndexFunc(email, func(r rune) bool { return unicode.IsSpace(r) || unicode.IsControl(r) }) < 0
}

func (s *server) changeCollaborator(w http.ResponseWriter, r *http.Request) {
	if r.URL.RawQuery != "" {
		fault(w, errInvalid)
		return
	}
	if r.Method == "PUT" && !s.limits.accept("invite:"+current(r), 60) {
		limited(w)
		return
	}
	member, ok := readSharingChange(w, r)
	if !ok {
		return
	}
	// This lock bounds concurrent snapshots to one. A slow edit upload must
	// not monopolize all transfer slots and prevent an owner revoking access.
	s.workspaceWrites.Lock()
	if s.session(w, r) != current(r) {
		s.workspaceWrites.Unlock()
		return
	}
	list, err := s.applySharingChange(r, member)
	s.workspaceWrites.Unlock()
	if err != nil {
		fault(w, err)
		return
	}
	if r.Method == "DELETE" && member.UserID == current(r) {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	writeJSON(w, 200, list)
}

func (s *server) applySharingChange(r *http.Request, member catalog.Collaborator) (collaboratorList, error) {
	var list collaboratorList
	ws, document, err := s.sharingScope(r)
	if err != nil {
		return list, err
	}
	var created string
	snapshot := func(alias string) error {
		if err := s.createProjection(r.Context(), ws, document, alias); err != nil {
			return err
		}
		created = alias
		return nil
	}
	var grant catalog.GrantChange
	switch {
	case ws.CanManage:
		grant, err = s.catalog.ChangeGrant(r.Context(), current(r), ws.SourceID, document, member, snapshot)
	case !ws.Inherited && r.Method == "DELETE" && member.UserID == current(r) && r.PathValue("document") == "":
		grant, err = s.catalog.LeaveShare(r.Context(), current(r), ws.ID)
	default:
		return list, errReadOnly
	}
	if err != nil {
		if created != "" {
			s.collectProjections(r, ws, []string{created})
		}
		return list, err
	}
	// A retried request must not interrupt following a collaborator's live selection.
	if grant.Changed {
		s.presence.remove(ws.SourceID, grant.UserID, document)
		s.notifyWorkspace(filepath.Join(s.root, ws.SourceID))
		s.collectProjections(r, ws, grant.Removed)
	}
	if ws.CanManage {
		list.Collaborators, err = s.catalog.SharingCollaborators(r.Context(), ws, document, current(r))
	}
	return list, err
}

func (s *server) collectProjections(r *http.Request, ws catalog.Workspace, aliases []string) {
	if len(aliases) == 0 {
		return
	}
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 5*time.Second)
	defer cancel()
	if err := s.dropProjections(ctx, ws, aliases); err != nil {
		log.Printf("discarding revoked document streams: %v", err)
	}
}
