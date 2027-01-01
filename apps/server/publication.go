package main

import (
	"context"
	"database/sql"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"r6/server/internal/publications"
)

type publicationState struct {
	Version   string               `json:"version"`
	Path      string               `json:"path"`
	Locked    bool                 `json:"locked"`
	ExpiresAt int64                `json:"expiresAt"`
	Current   *publicationSnapshot `json:"current,omitzero"`
	Posted    *publicationSnapshot `json:"posted,omitzero"`
}

type publicationChange struct {
	Action    string  `json:"action"`
	Version   string  `json:"version"`
	Source    string  `json:"source"`
	Password  *string `json:"password"`
	ExpiresAt *int64  `json:"expiresAt"`
	Duration  *int64  `json:"duration"`
}

func (s *server) registerPublications(prefix string) {
	for _, path := range []string{"publications/{document}", "private-publications/{document}"} {
		s.mux.HandleFunc("GET "+prefix+path, s.managePublication)
		s.mux.HandleFunc("PUT "+prefix+path, s.managePublication)
	}
}

func (in publicationChange) valid() bool {
	deadline := in.ExpiresAt != nil || in.Duration != nil
	if in.ExpiresAt != nil && in.Duration != nil {
		return false
	}
	switch in.Action {
	case "create":
		return in.Version == "" && hash.MatchString(in.Source) && deadline
	case "settings":
		return in.Version != "" && in.Source == "" && (deadline || in.Password != nil)
	case "update":
		return in.Version != "" && hash.MatchString(in.Source) && !deadline && in.Password == nil
	case "stop":
		return in.Version != "" && in.Source == "" && !deadline && in.Password == nil
	}
	return false
}

func (s *server) managePublication(w http.ResponseWriter, r *http.Request) {
	preview := r.Method == http.MethodGet && r.URL.RawQuery == "preview=1"
	if (!preview && r.URL.RawQuery != "") || !uuid.MatchString(r.PathValue("document")) {
		fault(w, errInvalid)
		return
	}
	var change publicationChange
	if r.Method == http.MethodPut {
		if !readRequest(w, r, &change) {
			return
		}
		if !change.valid() {
			fault(w, errInvalid)
			return
		}
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	var password []byte
	if change.Password != nil && *change.Password != "" {
		if !s.limits.accept("publication-password:"+current(r), 60) {
			limited(w)
			return
		}
		var err error
		password, err = hashPublicPassword(*change.Password)
		if err != nil {
			fault(w, err)
			return
		}
	}
	// An inline edition may first need to upload its immutable attachments.
	// Always re-authorize the request and re-read the version after any I/O.
	var state publicationState
	for range 2 {
		err := s.withRepairs(r.Context(), func() error {
			s.workspaceWrites.RLock()
			defer s.workspaceWrites.RUnlock()
			if s.session(w, r) != current(r) {
				return errResponded
			}
			var err error
			state, err = s.publicationAccess(r, change, password, preview)
			return err
		})
		if err == errResponded {
			return
		}
		if copies, ok := err.(*publicationCopies); ok {
			if err = copies.upload(r.Context(), s); err == nil {
				continue
			}
		}
		if err != nil {
			readFault(w, r, err)
			return
		}
		writeJSON(w, http.StatusOK, state)
		return
	}
	fault(w, errConflict)
}

type publicationTarget struct {
	server                                  *server
	workspace, dir, author, document, route string
}

func (s *server) publicationAccess(r *http.Request, in publicationChange, password []byte, preview bool) (publicationState, error) {
	ws, err := s.workspace(r, r.PathValue("workspace"), true)
	if err != nil {
		return publicationState{}, err
	}
	if !ws.CanManage || ws.DocumentID != "" {
		return publicationState{}, errReadOnly
	}
	if !ws.Published {
		return publicationState{}, errConflict
	}
	ctx := r.Context()
	t := publicationTarget{server: s, workspace: ws.ID, dir: filepath.Join(s.root, ws.ID), document: r.PathValue("document")}
	if strings.Contains(r.Pattern, "/private-publications/") {
		t.author = current(r)
		if err := s.catalog.CheckPersonalOrganization(ctx, t.author, ws.OrganizationID); err != nil {
			return publicationState{}, err
		}
	}
	t.route, err = s.catalog.PublicRoute(ctx, ws.ID, in.Action == "create")
	if err != nil {
		return publicationState{}, err
	}
	if t.route == "" {
		if in.Action != "" {
			return publicationState{}, errConflict
		}
		if !preview {
			return publicationState{}, nil
		}
	}
	db, err := existingDB(ctx, t.dir)
	if err != nil {
		return publicationState{}, err
	}
	defer db.Close()
	if t.route != "" && (preview || in.Action == "create" || in.Action == "update") {
		if err := s.prunePublications(ctx, db, ws.OrganizationID, false); err != nil {
			return publicationState{}, err
		}
	}
	var delta, budget int64
	var release func(int64)
	switch in.Action {
	case "create", "update":
		budget, release, err = s.reserveRange(ctx, ws.OrganizationID, 0, maxPayload)
		if err != nil {
			return publicationState{}, err
		}
		defer func() {
			if release != nil {
				release(delta)
			}
		}()
	case "stop":
		// Withdrawal must work even when another workspace cannot be read for a quota check.
		s.quota.mu.Lock()
		defer s.quota.mu.Unlock()
	}
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return publicationState{}, err
	}
	defer tx.Rollback()
	record, err := publications.Current(ctx, tx, t.author, t.document, preview)
	if err != nil {
		return publicationState{}, err
	}
	oldSize := record.Size
	expired := record.ExpiresAt != 0 && record.ExpiresAt <= time.Now().Unix()
	if expired || t.route == "" || !strings.HasPrefix(record.Token, t.route) {
		record = publications.Record{}
	}
	if in.Action == "" {
		if expired && !preview {
			if err := tx.Rollback(); err != nil {
				return publicationState{}, err
			}
			return publicationState{}, s.prunePublications(ctx, db, ws.OrganizationID, false)
		}
		return t.status(ctx, tx, record, preview)
	}
	if in.Version != record.Version {
		return publicationState{}, errConflict
	}
	if in.Action == "stop" {
		_, err = publications.Remove(ctx, tx, t.author, t.document)
		record = publications.Record{}
	} else {
		err = t.prepare(ctx, tx, &record, in, password, budget)
		if copies, ok := err.(*publicationCopies); ok {
			// Transfer the reservation to the upload. It outlives this transaction.
			copies.release, release = release, nil
		}
		if err != nil {
			return publicationState{}, err
		}
		if record.Size-oldSize > budget {
			return publicationState{}, errStorage
		}
		err = publications.Save(ctx, tx, t.author, t.document, record)
	}
	if err != nil {
		return publicationState{}, err
	}
	if err = tx.Commit(); err != nil {
		return publicationState{}, err
	}
	delta = record.Size - oldSize
	if in.Action == "stop" {
		return publicationState{}, s.quota.refundPublication(ws.OrganizationID, oldSize)
	}
	return publicationSummary(record), nil
}

func (s *server) prunePublications(ctx context.Context, db *sql.DB, org string, retired bool) error {
	s.quota.mu.Lock()
	defer s.quota.mu.Unlock()
	freed, err := publications.Prune(ctx, db, retired)
	if err != nil {
		return err
	}
	return s.quota.refundPublication(org, freed)
}

// Called while the quota lock protects both the database deletion and its accounting.
func (q *quota) refundPublication(org string, freed int64) error {
	if u := q.usage[org]; u != nil {
		if freed < 0 || freed > u.used {
			return errStorage
		}
		u.used -= freed
	}
	return nil
}
