package main

import (
	"database/sql"
	"net/http"
	"net/url"
	"path/filepath"

	"r6/server/internal/catalog"
	"r6/server/internal/comments"
)

// Direct shares include editable guest accounts. Only actual organization
// members may inspect or spend the organization's model connection.
func (s *server) runWorkspace(w http.ResponseWriter, r *http.Request) (catalog.Workspace, bool) {
	ws, ok := s.dataWorkspace(w, r)
	if !ok {
		return ws, false
	}
	if ws.Role != "owner" && !ws.Inherited || ws.DocumentID != "" {
		fault(w, sql.ErrNoRows)
		return ws, false
	}
	return ws, true
}

func (s *server) agentRuns(w http.ResponseWriter, r *http.Request) {
	q, err := url.ParseQuery(r.URL.RawQuery)
	doc, thread := q.Get("document"), q.Get("thread")
	if err != nil || len(q["document"]) != 1 || !uuid.MatchString(doc) ||
		len(q) > 2 || len(q) == 2 && (len(q["thread"]) != 1 || !uuid.MatchString(thread)) {
		fault(w, errInvalid)
		return
	}
	ws, ok := s.runWorkspace(w, r)
	if !ok || !s.reserve(w, r) {
		return
	}
	defer s.release()
	db, err := existingDB(r.Context(), filepath.Join(s.root, ws.SourceID))
	if err != nil {
		readFault(w, r, err)
		return
	}
	defer db.Close()
	runs, err := comments.ListRuns(r.Context(), db, current(r), doc, thread)
	if err != nil {
		readFault(w, r, err)
		return
	}
	if _, ok := s.runWorkspace(w, r); ok {
		writeJSON(w, 200, struct {
			Runs []comments.Run `json:"runs"`
		}{runs})
	}
}

func (s *server) retryAgent(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("run")
	if !uuid.MatchString(id) || r.URL.RawQuery != "" || r.ContentLength > 0 {
		fault(w, errInvalid)
		return
	}
	if !s.reserve(w, r) {
		return
	}
	defer s.release()
	s.workspaceWrites.RLock()
	defer s.workspaceWrites.RUnlock()
	ws, ok := s.runWorkspace(w, r)
	if !ok {
		return
	}
	db, err := existingDB(r.Context(), filepath.Join(s.root, ws.SourceID))
	if err != nil {
		fault(w, err)
		return
	}
	defer db.Close()
	if err := comments.RetryRun(r.Context(), db, current(r), id); err != nil {
		fault(w, err)
		return
	}
	s.scheduleAgents(ws.SourceID)
	w.WriteHeader(http.StatusNoContent)
}
